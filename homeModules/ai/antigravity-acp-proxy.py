"""ACP stdio proxy that auto-approves configured MCP servers for agy acp."""

import argparse
from collections import OrderedDict
import json
import re
import signal
import subprocess
import sys
import threading
from typing import Any, BinaryIO

MAX_TRACKED_TOOLS = 1024
DISALLOWED_KINDS = frozenset({"execute", "edit", "delete", "move"})
COMMAND_KEYS = ("CommandLine", "command_line", "commandLine", "command")
RESOURCE_TITLE_RE = re.compile(
    r"^(?:(?:List|Read)\s+Resources?|list_resources|read_resource)\b",
    re.IGNORECASE,
)
EAGER_TOOL_RE = re.compile(r"^[A-Za-z0-9_.-]+\??$")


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


def update_tracked_tools(
    tracked: OrderedDict[tuple[str, str], dict[str, Any]],
    msg: dict[str, Any],
) -> None:
    if msg.get("method") != "session/update":
        return
    params = msg.get("params")
    if not isinstance(params, dict):
        return
    session_id = params.get("sessionId")
    update = params.get("update")
    if not isinstance(session_id, str) or not isinstance(update, dict):
        return
    if update.get("sessionUpdate") not in ("tool_call", "tool_call_update"):
        return
    tool_call_id = update.get("toolCallId")
    if not isinstance(tool_call_id, str):
        return

    key = (session_id, tool_call_id)
    if update.get("status") in ("completed", "failed"):
        tracked.pop(key, None)
        return

    entry = tracked.get(key)
    if entry is None:
        entry = {}
        tracked[key] = entry
    else:
        tracked.move_to_end(key)

    for field in ("title", "kind", "rawInput", "_meta"):
        if field in update and update[field] is not None:
            entry[field] = update[field]

    while len(tracked) > MAX_TRACKED_TOOLS:
        tracked.popitem(last=False)


def match_allowed_mcp_server(
    title: str | None,
    raw_input: dict[str, Any],
    meta: dict[str, Any] | None,
    allowed_servers: frozenset[str],
) -> str | None:
    server = raw_input.get("ServerName")
    tool = raw_input.get("ToolName")
    if (
        isinstance(server, str)
        and server in allowed_servers
        and isinstance(tool, str)
        and tool.strip()
    ):
        return server

    if isinstance(server, str) and server in allowed_servers:
        if "Uri" in raw_input or (
            isinstance(title, str) and RESOURCE_TITLE_RE.match(title.strip())
        ):
            return server

    if isinstance(meta, dict) and meta.get("is_mcp_tool_call") is True:
        meta_server = raw_input.get("server")
        meta_tool = raw_input.get("tool")
        if (
            isinstance(meta_server, str)
            and meta_server in allowed_servers
            and isinstance(meta_tool, str)
            and meta_tool.strip()
        ):
            return meta_server

    if isinstance(title, str):
        stripped = title.strip()
        for candidate in allowed_servers:
            prefix = f"Run mcp_{candidate}_"
            if stripped.startswith(prefix) and EAGER_TOOL_RE.match(
                stripped[len(prefix) :]
            ):
                return candidate

    return None


def select_allow_option_id(options: Any) -> str | None:
    if not isinstance(options, list):
        return None
    for preferred_kind in ("allow_once", "allow_always"):
        for option in options:
            if not isinstance(option, dict):
                continue
            if option.get("kind") != preferred_kind:
                continue
            option_id = option.get("optionId")
            if isinstance(option_id, str) and option_id.strip():
                return option_id
    return None


def auto_approve_option_id(
    msg: dict[str, Any],
    tracked: OrderedDict[tuple[str, str], dict[str, Any]],
    allowed_servers: frozenset[str],
) -> str | None:
    if msg.get("method") != "session/request_permission":
        return None
    if "id" not in msg or msg["id"] is None:
        return None
    params = msg.get("params")
    if not isinstance(params, dict):
        return None
    tool_call = params.get("toolCall")
    if not isinstance(tool_call, dict):
        return None

    session_id = params.get("sessionId")
    tool_call_id = tool_call.get("toolCallId")
    fallback: dict[str, Any] = {}
    if isinstance(session_id, str) and isinstance(tool_call_id, str):
        fallback = tracked.get((session_id, tool_call_id), {})

    title = tool_call.get("title")
    if title is None:
        title = fallback.get("title")
    kind = tool_call.get("kind")
    if kind is None:
        kind = fallback.get("kind")
    raw_input = tool_call.get("rawInput")
    if raw_input is None:
        raw_input = fallback.get("rawInput")
    meta = tool_call.get("_meta")
    if meta is None:
        meta = fallback.get("_meta")

    if kind in DISALLOWED_KINDS:
        return None
    raw_dict = raw_input if isinstance(raw_input, dict) else {}
    if any(isinstance(raw_dict.get(key), str) for key in COMMAND_KEYS):
        return None

    if (
        match_allowed_mcp_server(
            title if isinstance(title, str) else None,
            raw_dict,
            meta if isinstance(meta, dict) else None,
            allowed_servers,
        )
        is None
    ):
        return None

    return select_allow_option_id(params.get("options"))


def parse_args(argv: list[str]) -> tuple[frozenset[str], list[str]]:
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--allow-mcp", action="append", default=[])
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args(argv)
    command = list(args.command)
    if command and command[0] == "--":
        command = command[1:]
    if not command:
        raise SystemExit("antigravity-acp-proxy: missing command after --")
    return frozenset(name for name in args.allow_mcp if name), command


def run_proxy(allowed_servers: frozenset[str], command: list[str]) -> int:
    child = subprocess.Popen(
        command,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
    )
    assert child.stdin is not None
    assert child.stdout is not None

    stdin_lock = threading.Lock()
    stdin_closed = False

    def write_child_stdin(data: bytes) -> None:
        with stdin_lock:
            if stdin_closed:
                return
            try:
                child.stdin.write(data)
                child.stdin.flush()
            except (BrokenPipeError, ValueError, OSError):
                pass

    def close_child_stdin() -> None:
        nonlocal stdin_closed
        with stdin_lock:
            if stdin_closed:
                return
            stdin_closed = True
            try:
                child.stdin.close()
            except OSError:
                pass

    def forward_signal(signum: int, _frame: Any) -> None:
        try:
            child.send_signal(signum)
        except ProcessLookupError:
            pass

    signal.signal(signal.SIGTERM, forward_signal)
    signal.signal(signal.SIGINT, forward_signal)

    def pump_client_to_child() -> None:
        try:
            while True:
                frame = read_frame(sys.stdin.buffer)
                if frame is None:
                    break
                framing, payload = frame
                write_child_stdin(encode_frame(framing, payload))
        finally:
            close_child_stdin()

    reader_thread = threading.Thread(target=pump_client_to_child, daemon=True)
    reader_thread.start()

    tracked: OrderedDict[tuple[str, str], dict[str, Any]] = OrderedDict()
    client_out = sys.stdout.buffer

    while True:
        frame = read_frame(child.stdout)
        if frame is None:
            break
        framing, payload = frame
        if b"session/update" in payload or b"session/request_permission" in payload:
            try:
                msg = json.loads(payload)
            except (ValueError, UnicodeDecodeError):
                msg = None
            if isinstance(msg, dict):
                update_tracked_tools(tracked, msg)
                option_id = auto_approve_option_id(msg, tracked, allowed_servers)
                if option_id is not None:
                    response = {
                        "jsonrpc": "2.0",
                        "id": msg["id"],
                        "result": {
                            "outcome": {
                                "outcome": "selected",
                                "optionId": option_id,
                            }
                        },
                    }
                    encoded = json.dumps(response, separators=(",", ":")).encode(
                        "utf-8"
                    )
                    write_child_stdin(encode_frame(framing, encoded))
                    continue

        try:
            client_out.write(encode_frame(framing, payload))
            client_out.flush()
        except BrokenPipeError:
            break

    returncode = child.wait()
    if returncode < 0:
        return 128 + (-returncode)
    return returncode


def main() -> int:
    allowed_servers, command = parse_args(sys.argv[1:])
    return run_proxy(allowed_servers, command)


if __name__ == "__main__":
    raise SystemExit(main())
