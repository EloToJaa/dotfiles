#!/usr/bin/env python3
"""Per-session desktop MCP wrapper backed by virtual-display-daemon.

Lazily acquires a private Xvnc screen on the first tool call, holds a Unix
socket lease open for the lifetime of the MCP session (triggering the daemon's
30-minute post-disconnect TTL on exit), proxies computer-use-linux tools to a
child bound to that private screen, and adds screen/Chrome management tools.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import threading
from typing import Any, BinaryIO
import uuid

SESSION_ENV_VARS = (
    "VIRTUAL_DISPLAY_SESSION",
    "T3CODE_THREAD_ID",
    "CLAUDE_SESSION_ID",
    "CODEX_THREAD_ID",
    "AGY_CONVERSATION_ID",
)

STRIPPED_HOST_SESSION_VARS = (
    "WAYLAND_DISPLAY",
    "WAYLAND_SOCKET",
    "XAUTHORITY",
    "NIXOS_OZONE_WL",
    "ELECTRON_OZONE_PLATFORM_HINT",
    "UMBRIEL_SOCKET",
    "HYPRLAND_INSTANCE_SIGNATURE",
    "NIRI_SOCKET",
    "SWAYSOCK",
    "I3SOCK",
    "DESKTOP_SESSION",
    "GNOME_DESKTOP_SESSION_ID",
    "KDE_FULL_SESSION",
    "SESSION_MANAGER",
)

SCREEN_INSTRUCTIONS = (
    "Private virtual display mode is active: each agent session automatically "
    "receives its own isolated 1440x900 X11 screen (Xvnc + Openbox + tint2 with "
    "window names and a seconds clock) on the first desktop tool call, and the "
    "screen persists for 30 minutes after disconnect. Use `open_chrome` to launch "
    "Chrome with a dedicated profile for this screen, `launch_app` to start other "
    "GUI apps on it, `screen_info` to inspect its DISPLAY and shareable VNC URLs "
    "(`novnc_url` for interactive browser control, `novnc_view_only_url` for "
    "read-only viewing, `vnc_url` for native VNC clients), and `close_screen` to "
    "release it early. When the user asks to view your screen or take over a "
    "login/CAPTCHA, call `screen_info` and send them `novnc_url`."
)

EXTRA_TOOLS: list[dict[str, Any]] = [
    {
        "name": "screen_info",
        "description": (
            "Acquire (or reattach to) this session's private virtual display and "
            "return its DISPLAY, VNC/noVNC URL, Chrome profile directory, and env."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "session_id": {
                    "type": "string",
                    "description": (
                        "Optional explicit session ID to attach or reattach to "
                        "(e.g., to resume a disconnected screen within 30 minutes)."
                    ),
                }
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "open_chrome",
        "description": (
            "Launch Chrome/Chromium on this session's private virtual display "
            "using an isolated profile directory dedicated to this screen."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "url": {
                    "type": "string",
                    "description": "Optional URL to open in the new browser window.",
                },
                "args": {
                    "type": "array",
                    "items": {"type": "string"},
                    "description": "Optional extra Chromium command-line flags.",
                },
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "launch_app",
        "description": (
            "Launch a GUI application on this session's private virtual display. "
            "The process inherits this screen's DISPLAY and isolated AT-SPI bus "
            "and is cleaned up when the screen expires."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "command": {
                    "type": "array",
                    "items": {"type": "string"},
                    "minItems": 1,
                    "description": "Executable and arguments to launch.",
                },
                "cwd": {
                    "type": "string",
                    "description": "Optional working directory for the process.",
                },
                "env": {
                    "type": "object",
                    "additionalProperties": {"type": "string"},
                    "description": "Optional extra environment variables.",
                },
            },
            "required": ["command"],
            "additionalProperties": False,
        },
    },
    {
        "name": "close_screen",
        "description": (
            "Immediately destroy this session's private virtual display instead "
            "of waiting for the 30-minute post-disconnect timeout."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {},
            "additionalProperties": False,
        },
    },
]


def default_socket_path() -> Path:
    env_sock = os.environ.get("VIRTUAL_DISPLAY_SOCKET")
    if env_sock:
        return Path(env_sock)
    xdg_runtime = os.environ.get("XDG_RUNTIME_DIR")
    if xdg_runtime:
        return Path(xdg_runtime) / "virtual-display" / "daemon.sock"
    return Path(f"/tmp/virtual-display-{os.getuid()}/daemon.sock")


def resolve_default_session_id() -> str:
    for var in SESSION_ENV_VARS:
        value = os.environ.get(var, "").strip()
        if value:
            return value
    return f"mcp-{uuid.uuid4().hex[:12]}"


def read_exact(stream: BinaryIO, length: int) -> bytes | None:
    chunks: list[bytes] = []
    remaining = length
    while remaining > 0:
        chunk = stream.read(remaining)
        if not chunk:
            return None
        chunks.append(chunk)
        remaining -= len(chunk)
    return b"".join(chunks)


def read_frame(stream: BinaryIO) -> tuple[str, bytes] | None:
    while True:
        line = stream.readline()
        if not line:
            return None
        if line in (b"\n", b"\r\n"):
            continue
        if line.lower().startswith(b"content-length:"):
            try:
                content_length = int(line.split(b":", 1)[1].strip())
            except ValueError:
                return ("ndjson", line)
            while True:
                header = stream.readline()
                if not header:
                    return None
                if header in (b"\n", b"\r\n"):
                    break
            payload = read_exact(stream, content_length)
            if payload is None:
                return None
            return ("lsp", payload)
        return ("ndjson", line)


def encode_frame(framing: str, payload: bytes) -> bytes:
    if framing == "lsp":
        header = f"Content-Length: {len(payload)}\r\n\r\n".encode("ascii")
        return header + payload
    if payload.endswith(b"\n"):
        return payload
    return payload + b"\n"


def json_tool_result(data: Any, *, is_error: bool = False) -> dict[str, Any]:
    text = data if isinstance(data, str) else json.dumps(data, indent=2)
    result: dict[str, Any] = {
        "content": [{"type": "text", "text": text}],
    }
    if is_error:
        result["isError"] = True
    return result


class DaemonLease:
    """Persistent Unix-socket connection holding a screen lease."""

    def __init__(self, socket_path: Path) -> None:
        self.socket_path = socket_path
        self._sock: socket.socket | None = None
        self._rfile: Any = None
        self._lock = threading.Lock()
        self.generation: int = 0

    @property
    def is_connected(self) -> bool:
        return self._sock is not None

    def _ensure_connected(self) -> None:
        if self._sock is not None:
            return
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(20.0)
        sock.connect(str(self.socket_path))
        self._sock = sock
        self._rfile = sock.makefile("rb")
        self.generation += 1

    def request(self, payload: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            self._ensure_connected()
            assert self._sock is not None
            assert self._rfile is not None
            encoded = (json.dumps(payload, separators=(",", ":")) + "\n").encode()
            try:
                self._sock.sendall(encoded)
                raw = self._rfile.readline()
            except OSError as exc:
                self.close()
                raise RuntimeError(
                    f"virtual-display daemon connection failed: {exc}"
                ) from exc
            if not raw:
                self.close()
                raise RuntimeError("virtual-display daemon closed connection")
            return json.loads(raw.decode("utf-8"))

    def close(self) -> None:
        if self._rfile is not None:
            try:
                self._rfile.close()
            except OSError:
                pass
            self._rfile = None
        if self._sock is not None:
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None


class DesktopMcpProxy:
    """Lazy per-session MCP proxy over computer-use-linux and virtual-display."""

    def __init__(
        self,
        *,
        socket_path: Path,
        backend_cmd: list[str],
        session_id: str,
        extra_env: dict[str, str] | None = None,
    ) -> None:
        self.socket_path = socket_path
        self.backend_cmd = backend_cmd
        self.session_id = session_id
        self.extra_env = dict(extra_env or {})

        self._lease = DaemonLease(socket_path)
        self._lease_generation: int = -1
        self._screen: dict[str, Any] | None = None
        self._backend: subprocess.Popen[bytes] | None = None
        self._backend_identity: tuple[Any, ...] | None = None
        self._init_request: dict[str, Any] | None = None
        self._initialized_sent = False
        self._cached_init_result: dict[str, Any] | None = None
        self._cached_backend_tools: list[dict[str, Any]] | None = None
        self._out_lock = threading.Lock()
        self._framing = "ndjson"

    def _write_message(
        self, stream: BinaryIO, message: dict[str, Any], framing: str | None = None
    ) -> None:
        payload = json.dumps(message, separators=(",", ":")).encode("utf-8")
        frame = encode_frame(framing or self._framing, payload)
        with self._out_lock:
            stream.write(frame)
            stream.flush()

    def _send_to_proc(
        self, proc: subprocess.Popen[bytes], message: dict[str, Any]
    ) -> None:
        assert proc.stdin is not None
        payload = json.dumps(message, separators=(",", ":")).encode("utf-8") + b"\n"
        proc.stdin.write(payload)
        proc.stdin.flush()

    def _recv_response_from_proc(
        self, proc: subprocess.Popen[bytes], expected_id: Any
    ) -> dict[str, Any]:
        assert proc.stdout is not None
        while True:
            frame = read_frame(proc.stdout)
            if frame is None:
                raise RuntimeError("desktop backend MCP server exited unexpectedly")
            _, payload = frame
            try:
                msg = json.loads(payload.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError):
                continue
            if not isinstance(msg, dict):
                continue
            if "id" in msg and msg.get("id") == expected_id:
                return msg

    def _probe_backend_metadata(self, init_req: dict[str, Any]) -> None:
        if (
            self._cached_init_result is not None
            and self._cached_backend_tools is not None
        ):
            return
        env = os.environ.copy()
        for var in STRIPPED_HOST_SESSION_VARS:
            env.pop(var, None)
        env.pop("DISPLAY", None)
        env["XDG_SESSION_TYPE"] = "x11"
        env["XDG_CURRENT_DESKTOP"] = "Openbox"
        env["COMPUTER_USE_LINUX_INDICATOR"] = "0"
        env.update(self.extra_env)
        proc = subprocess.Popen(
            self.backend_cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=sys.stderr,
            env=env,
        )
        try:
            probe_init = {
                "jsonrpc": "2.0",
                "id": "__probe_init__",
                "method": "initialize",
                "params": init_req.get("params") or {},
            }
            self._send_to_proc(proc, probe_init)
            init_resp = self._recv_response_from_proc(proc, "__probe_init__")
            result = init_resp.get("result")
            if isinstance(result, dict):
                self._cached_init_result = dict(result)
                existing_instructions = str(result.get("instructions") or "").strip()
                if existing_instructions:
                    self._cached_init_result["instructions"] = (
                        f"{SCREEN_INSTRUCTIONS}\n\n{existing_instructions}"
                    )
                else:
                    self._cached_init_result["instructions"] = SCREEN_INSTRUCTIONS

            self._send_to_proc(
                proc, {"jsonrpc": "2.0", "method": "notifications/initialized"}
            )
            self._send_to_proc(
                proc,
                {"jsonrpc": "2.0", "id": "__probe_tools__", "method": "tools/list"},
            )
            tools_resp = self._recv_response_from_proc(proc, "__probe_tools__")
            tools_result = tools_resp.get("result")
            if isinstance(tools_result, dict) and isinstance(
                tools_result.get("tools"), list
            ):
                self._cached_backend_tools = list(tools_result["tools"])
            else:
                self._cached_backend_tools = []
        finally:
            self._stop_proc(proc)

    def _stop_proc(self, proc: subprocess.Popen[bytes] | None) -> None:
        if proc is None:
            return
        try:
            if proc.stdin is not None:
                proc.stdin.close()
        except OSError:
            pass
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=2.0)
            except subprocess.TimeoutExpired:
                proc.kill()
                try:
                    proc.wait(timeout=1.0)
                except subprocess.SubprocessError:
                    pass

    @staticmethod
    def _screen_identity(screen: dict[str, Any]) -> tuple[Any, ...]:
        return (
            screen.get("instance_id"),
            screen.get("display"),
            screen.get("session_id"),
        )

    def _invalidate_backend(self) -> None:
        self._stop_proc(self._backend)
        self._backend = None
        self._backend_identity = None

    def _sync_screen_from_response(
        self, expected_screen: dict[str, Any], returned_screen: Any
    ) -> dict[str, Any]:
        if not isinstance(returned_screen, dict):
            return expected_screen
        if self._screen_identity(returned_screen) != self._screen_identity(
            expected_screen
        ):
            self._invalidate_backend()
            self._screen = None
            return self._ensure_screen(
                str(returned_screen.get("session_id") or self.session_id)
            )
        self._screen = returned_screen
        return returned_screen

    def _ensure_screen(self, session_id: str | None = None) -> dict[str, Any]:
        target_sid = (session_id or "").strip() or self.session_id
        if (
            self._screen is not None
            and target_sid == self.session_id
            and self._lease.is_connected
            and self._lease.generation == self._lease_generation
        ):
            try:
                check = self._lease.request(
                    {"op": "get", "session_id": self.session_id}
                )
            except RuntimeError:
                check = {"ok": False}
            if (
                check.get("ok")
                and isinstance(check.get("screen"), dict)
                and self._lease.generation == self._lease_generation
                and self._screen_identity(check["screen"])
                == self._screen_identity(self._screen)
            ):
                self._screen = check["screen"]
                return self._screen
            self._invalidate_backend()
            self._screen = None

        if self._screen is not None and target_sid != self.session_id:
            self._invalidate_backend()
            self._lease.close()
            self._screen = None
            self._lease_generation = -1

        self.session_id = target_sid
        resp = self._lease.request(
            {"op": "acquire", "session_id": self.session_id, "hold": True}
        )
        if not resp.get("ok"):
            raise RuntimeError(str(resp.get("error") or "failed to acquire screen"))
        screen = resp["screen"]
        if (
            self._backend_identity is not None
            and self._screen_identity(screen) != self._backend_identity
        ):
            self._invalidate_backend()
        self.session_id = str(screen["session_id"])
        self._screen = screen
        self._lease_generation = self._lease.generation
        return screen

    def _ensure_backend(self) -> subprocess.Popen[bytes]:
        screen = self._ensure_screen()
        identity = self._screen_identity(screen)
        if (
            self._backend is not None
            and self._backend.poll() is None
            and self._backend_identity == identity
        ):
            return self._backend
        self._invalidate_backend()

        env = os.environ.copy()
        for var in STRIPPED_HOST_SESSION_VARS:
            env.pop(var, None)
        env["COMPUTER_USE_LINUX_INDICATOR"] = "0"
        env.update(self.extra_env)
        env.update(screen.get("env") or {})

        proc = subprocess.Popen(
            self.backend_cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=sys.stderr,
            env=env,
        )
        init_params = (
            (self._init_request or {}).get("params")
            if isinstance(self._init_request, dict)
            else None
        ) or {
            "protocolVersion": "2024-11-05",
            "capabilities": {},
            "clientInfo": {"name": "virtual-display-mcp", "version": "1.0"},
        }
        self._send_to_proc(
            proc,
            {
                "jsonrpc": "2.0",
                "id": "__backend_init__",
                "method": "initialize",
                "params": init_params,
            },
        )
        self._recv_response_from_proc(proc, "__backend_init__")
        self._send_to_proc(
            proc, {"jsonrpc": "2.0", "method": "notifications/initialized"}
        )
        self._backend = proc
        self._backend_identity = identity
        return proc

    def _handle_custom_tool(
        self, name: str, arguments: dict[str, Any]
    ) -> dict[str, Any]:
        if name == "screen_info":
            raw_sid = arguments.get("session_id")
            sid = str(raw_sid) if raw_sid is not None else None
            screen = self._ensure_screen(sid)
            return json_tool_result(screen)

        if name == "open_chrome":
            screen = self._ensure_screen()
            url = arguments.get("url")
            extra_args = arguments.get("args")
            resp = self._lease.request(
                {
                    "op": "launch_chrome",
                    "session_id": screen["session_id"],
                    "url": str(url) if url else None,
                    "args": extra_args if isinstance(extra_args, list) else None,
                }
            )
            if not resp.get("ok"):
                return json_tool_result(
                    {"error": resp.get("error", "failed to launch Chrome")},
                    is_error=True,
                )
            screen = self._sync_screen_from_response(screen, resp.get("screen"))
            return json_tool_result(
                {
                    "pid": resp.get("pid"),
                    "display": screen["display"],
                    "session_id": screen["session_id"],
                    "chrome_profile_dir": screen["chrome_profile_dir"],
                    "novnc_url": screen.get("novnc_url"),
                    "novnc_view_only_url": screen.get("novnc_view_only_url"),
                    "vnc_url": screen.get("vnc_url"),
                }
            )

        if name == "launch_app":
            screen = self._ensure_screen()
            command = arguments.get("command")
            if not isinstance(command, list) or not command:
                return json_tool_result(
                    {"error": "`command` must be a non-empty list of strings"},
                    is_error=True,
                )
            resp = self._lease.request(
                {
                    "op": "launch",
                    "session_id": screen["session_id"],
                    "command": [str(part) for part in command],
                    "cwd": arguments.get("cwd"),
                    "env": arguments.get("env"),
                }
            )
            if not resp.get("ok"):
                return json_tool_result(
                    {"error": resp.get("error", "failed to launch app")},
                    is_error=True,
                )
            screen = self._sync_screen_from_response(screen, resp.get("screen"))
            return json_tool_result(
                {
                    "pid": resp.get("pid"),
                    "display": screen["display"],
                    "session_id": screen["session_id"],
                    "novnc_url": screen.get("novnc_url"),
                    "novnc_view_only_url": screen.get("novnc_view_only_url"),
                    "vnc_url": screen.get("vnc_url"),
                }
            )

        if name == "close_screen":
            if self._screen is None:
                return json_tool_result(
                    {"closed": False, "reason": "no private screen allocated yet"}
                )
            sid = str(self._screen["session_id"])
            self._invalidate_backend()
            try:
                resp = self._lease.request({"op": "release", "session_id": sid})
            finally:
                self._lease.close()
                self._screen = None
                self._lease_generation = -1
            return json_tool_result(
                {"closed": bool(resp.get("released")), "session_id": sid}
            )

        return json_tool_result({"error": f"unknown tool: {name}"}, is_error=True)

    def handle_message(self, msg: dict[str, Any]) -> dict[str, Any] | None:
        method = msg.get("method")
        req_id = msg.get("id")
        is_notification = "id" not in msg or req_id is None

        if method == "initialize":
            self._init_request = msg
            try:
                self._probe_backend_metadata(msg)
            except Exception as exc:
                self._cached_init_result = {
                    "protocolVersion": (msg.get("params") or {}).get(
                        "protocolVersion", "2024-11-05"
                    ),
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "virtual-display-mcp", "version": "1.0"},
                    "instructions": SCREEN_INSTRUCTIONS,
                }
                self._cached_backend_tools = []
                print(
                    f"virtual-display-mcp: backend probe warning: {exc}",
                    file=sys.stderr,
                )
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": self._cached_init_result,
            }

        if method == "notifications/initialized":
            self._initialized_sent = True
            return None

        if method == "ping":
            if is_notification:
                return None
            return {"jsonrpc": "2.0", "id": req_id, "result": {}}

        if method == "tools/list":
            if self._cached_backend_tools is None:
                try:
                    self._probe_backend_metadata(self._init_request or {})
                except Exception:
                    self._cached_backend_tools = []
            existing_names = {
                t.get("name")
                for t in (self._cached_backend_tools or [])
                if isinstance(t, dict)
            }
            merged = list(self._cached_backend_tools or [])
            for extra in EXTRA_TOOLS:
                if extra["name"] not in existing_names:
                    merged.append(extra)
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"tools": merged},
            }

        if method == "tools/call":
            params = msg.get("params") or {}
            tool_name = str(params.get("name") or "")
            arguments = params.get("arguments") or {}
            if not isinstance(arguments, dict):
                arguments = {}

            if tool_name in {
                "screen_info",
                "open_chrome",
                "launch_app",
                "close_screen",
            }:
                try:
                    result = self._handle_custom_tool(tool_name, arguments)
                except Exception as exc:
                    result = json_tool_result({"error": str(exc)}, is_error=True)
                return {"jsonrpc": "2.0", "id": req_id, "result": result}

            try:
                proc = self._ensure_backend()
                self._send_to_proc(proc, msg)
                return self._recv_response_from_proc(proc, req_id)
            except Exception as exc:
                return {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": json_tool_result({"error": str(exc)}, is_error=True),
                }

        if is_notification:
            if self._backend is not None and self._backend.poll() is None:
                try:
                    self._send_to_proc(self._backend, msg)
                except OSError:
                    pass
            return None

        if self._backend is not None and self._backend.poll() is None:
            try:
                self._send_to_proc(self._backend, msg)
                return self._recv_response_from_proc(self._backend, req_id)
            except Exception as exc:
                return {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "error": {"code": -32603, "message": str(exc)},
                }

        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": -32601, "message": f"Method not found: {method}"},
        }

    def close(self) -> None:
        self._stop_proc(self._backend)
        self._backend = None
        self._lease.close()

    def serve_stdio(
        self, stdin: BinaryIO | None = None, stdout: BinaryIO | None = None
    ) -> int:
        in_stream = stdin or sys.stdin.buffer
        out_stream = stdout or sys.stdout.buffer
        try:
            while True:
                frame = read_frame(in_stream)
                if frame is None:
                    break
                framing, payload = frame
                self._framing = framing
                try:
                    msg = json.loads(payload.decode("utf-8"))
                except (UnicodeDecodeError, json.JSONDecodeError):
                    continue
                if not isinstance(msg, dict):
                    continue
                resp = self.handle_message(msg)
                if resp is not None:
                    self._write_message(out_stream, resp, framing)
        finally:
            self.close()
        return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="virtual-display-mcp",
        description="Per-session desktop MCP wrapper for virtual-display-daemon.",
    )
    parser.add_argument(
        "--socket",
        help="Path to virtual-display daemon Unix socket.",
    )
    parser.add_argument(
        "--session-id",
        help="Explicit session ID (defaults to harness env var or fresh UUID).",
    )
    parser.add_argument(
        "backend",
        nargs=argparse.REMAINDER,
        help="Underlying MCP server command after -- (e.g. -- computer-use-linux mcp).",
    )
    args = parser.parse_args(argv)

    backend_cmd = list(args.backend or [])
    if backend_cmd and backend_cmd[0] == "--":
        backend_cmd = backend_cmd[1:]
    if not backend_cmd:
        backend_cmd = ["computer-use-linux", "mcp"]

    socket_path = Path(args.socket) if args.socket else default_socket_path()
    session_id = args.session_id or resolve_default_session_id()

    proxy = DesktopMcpProxy(
        socket_path=socket_path,
        backend_cmd=backend_cmd,
        session_id=session_id,
    )

    def _handle_sig(_signum: int, _frame: Any) -> None:
        proxy.close()
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, _handle_sig)
    signal.signal(signal.SIGINT, _handle_sig)
    return proxy.serve_stdio()


if __name__ == "__main__":
    raise SystemExit(main())
