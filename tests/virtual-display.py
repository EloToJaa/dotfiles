"""Unit and integration tests for homeModules/ai/virtual-display."""

from __future__ import annotations

import asyncio
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import threading
import time
from typing import Any

sys.dont_write_bytecode = True

REPO = Path(__file__).resolve().parents[1]
VD_DIR = REPO / "homeModules/ai/virtual-display"


def _load_module(name: str, path: Path) -> Any:
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


daemon = _load_module("virtual_display_daemon", VD_DIR / "daemon.py")
mcp_wrapper = _load_module("virtual_display_mcp", VD_DIR / "mcp_wrapper.py")


class FakeBackend:
    """In-memory ScreenBackend for deterministic lifecycle testing."""

    def __init__(self, runtime_dir: Path) -> None:
        self.runtime_dir = runtime_dir
        self.gpu_available = True
        self.render_node = "/dev/dri/renderD128"
        self.started: list[str] = []
        self.stopped: list[str] = []
        self.launched_chrome: list[tuple[str, str | None, list[str] | None, str]] = []
        self.launched_apps: list[tuple[str, list[str], str | None]] = []
        self._next_pid = 4000

    def is_display_available(self, display_number: int) -> bool:
        return True

    async def start_screen(
        self,
        slot: int,
        session_id: str,
        display_number: int,
        vnc_port: int,
    ) -> Any:
        screen_dir = self.runtime_dir / "screens" / f"d{display_number}"
        profile_dir = self.runtime_dir / "profiles" / f"d{display_number}"
        screen_dir.mkdir(parents=True, exist_ok=True)
        profile_dir.mkdir(parents=True, exist_ok=True)
        self.started.append(session_id)
        return daemon.ScreenInstance(
            slot=slot,
            session_id=session_id,
            display_number=display_number,
            vnc_port=vnc_port,
            token=f"d{display_number}",
            width=1440,
            height=900,
            gpu=True,
            render_node=self.render_node,
            screen_dir=screen_dir,
            chrome_profile_dir=profile_dir,
            env={
                "DISPLAY": f":{display_number}",
                "XDG_SESSION_TYPE": "x11",
                "VIRTUAL_DISPLAY_SESSION": session_id,
                "VIRTUAL_DISPLAY_CHROME_PROFILE": str(profile_dir),
            },
            created_at=time.time(),
        )

    def stop_screen(self, screen: Any) -> None:
        self.stopped.append(screen.session_id)

    def launch_chrome(
        self,
        screen: Any,
        url: str | None = None,
        extra_args: list[str] | None = None,
    ) -> int:
        self._next_pid += 1
        self.launched_chrome.append(
            (screen.session_id, url, extra_args, str(screen.chrome_profile_dir))
        )
        return self._next_pid

    def launch_app(
        self,
        screen: Any,
        command: list[str],
        cwd: str | None = None,
        extra_env: dict[str, str] | None = None,
    ) -> int:
        self._next_pid += 1
        self.launched_apps.append((screen.session_id, command, cwd))
        return self._next_pid


async def test_multi_screen_isolation_and_cap() -> None:
    with tempfile.TemporaryDirectory(prefix="vd-test-") as tmp:
        rt = Path(tmp)
        cfg = daemon.DaemonConfig(
            runtime_dir=rt,
            socket_path=rt / "daemon.sock",
            max_screens=3,
            idle_ttl=0.25,
            reap_interval=0.05,
            novnc_base_url="https://de.worker.elotoja.com",
        )
        backend = FakeBackend(rt)
        mgr = daemon.ScreenManager(cfg, backend)
        mgr.prepare_runtime()

        # Concurrent acquisitions get distinct displays, VNC ports, and Chrome profiles
        s1, s2, s3 = await asyncio.gather(
            mgr.acquire("agent-1", hold=True),
            mgr.acquire("agent-2", hold=True),
            mgr.acquire("agent-3", hold=True),
        )
        assert len({s1.display, s2.display, s3.display}) == 3
        assert len({s1.vnc_port, s2.vnc_port, s3.vnc_port}) == 3
        assert (
            len({s1.chrome_profile_dir, s2.chrome_profile_dir, s3.chrome_profile_dir})
            == 3
        )
        info1 = s1.to_dict(cfg.novnc_base_url)
        assert info1["novnc_url"].startswith(
            "https://de.worker.elotoja.com/vnc.html?autoconnect=1&resize=scale&path=websockify%3Ftoken%3D"
        )
        assert info1["novnc_view_only_url"] == f"{info1['novnc_url']}&view_only=1"
        assert info1["vnc_url"] == f"vnc://127.0.0.1:{s1.vnc_port}"
        assert s1.to_dict(None)["novnc_url"] is None

        # VNC tokens and screens.json manifest reflect all 3 active screens
        for screen in (s1, s2, s3):
            token_text = (rt / "tokens" / screen.token).read_text().strip()
            assert token_text == f"{screen.token}: 127.0.0.1:{screen.vnc_port}"
        manifest = json.loads((rt / "web" / "screens.json").read_text())
        assert len(manifest["screens"]) == 3

        # Cap reached when all screens are actively held
        try:
            await mgr.acquire("agent-4", hold=True)
            raise AssertionError("Expected max screens error")
        except RuntimeError as exc:
            assert "Maximum screen limit" in str(exc)

        # Disconnect agent-2 -> stays alive during grace period, can be reattached
        await mgr.disconnect_client("agent-2")
        assert s2.active_clients == 0
        assert s2.expires_at is not None

        reattached = await mgr.acquire("agent-2", hold=True)
        assert reattached.display == s2.display
        assert reattached.expires_at is None
        assert reattached.active_clients == 1

        # Disconnect agent-2 again, then acquiring agent-4 at cap evicts idle agent-2
        await mgr.disconnect_client("agent-2")
        s4 = await mgr.acquire("agent-4", hold=True)
        assert s4.display == s2.display
        assert "agent-2" in backend.stopped

        # Disconnect agent-1 and wait for idle_ttl expiry -> reaped automatically
        await mgr.disconnect_client("agent-1")
        await asyncio.sleep(0.35)
        reaped = await mgr.reap_expired()
        assert "agent-1" in reaped
        assert not (rt / "tokens" / s1.token).exists()

        await mgr.shutdown_all()


async def test_socket_disconnect_and_mcp_wrapper() -> None:
    with tempfile.TemporaryDirectory(prefix="vd-mcp-") as tmp:
        rt = Path(tmp)
        sock_path = rt / "daemon.sock"
        cfg = daemon.DaemonConfig(
            runtime_dir=rt,
            socket_path=sock_path,
            max_screens=40,
            idle_ttl=1.2,
            reap_interval=0.05,
        )
        backend = FakeBackend(rt)
        mgr = daemon.ScreenManager(cfg, backend)
        server = daemon.DaemonServer(mgr)
        await server.start()

        # Tiny fake computer-use-linux MCP backend script
        fake_mcp = rt / "fake_backend.py"
        fake_mcp.write_text(
            """
import json, os, sys
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    msg = json.loads(line)
    method = msg.get("method")
    req_id = msg.get("id")
    if method == "initialize":
        resp = {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "protocolVersion": "2024-11-05",
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "fake-desktop", "version": "1.0"},
                "instructions": "Base desktop instructions.",
            },
        }
    elif method == "tools/list":
        resp = {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "tools": [
                    {"name": "screenshot", "description": "Take a screenshot", "inputSchema": {"type": "object"}}
                ]
            },
        }
    elif method == "tools/call":
        resp = {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "content": [{
                    "type": "text",
                    "text": json.dumps({
                        "tool": msg["params"]["name"],
                        "display": os.environ.get("DISPLAY"),
                        "session": os.environ.get("VIRTUAL_DISPLAY_SESSION"),
                        "indicator": os.environ.get("COMPUTER_USE_LINUX_INDICATOR"),
                    })
                }]
            },
        }
    else:
        continue
    sys.stdout.write(json.dumps(resp) + "\\n")
    sys.stdout.flush()
""".lstrip()
        )

        # Run two MCP proxies concurrently on threads against the live asyncio daemon
        close_barrier = threading.Barrier(2)

        def run_mcp_session(session_id: str, url: str) -> dict[str, Any]:
            proxy = mcp_wrapper.DesktopMcpProxy(
                socket_path=sock_path,
                backend_cmd=[sys.executable, str(fake_mcp)],
                session_id=session_id,
            )
            init_resp = proxy.handle_message(
                {
                    "jsonrpc": "2.0",
                    "id": 1,
                    "method": "initialize",
                    "params": {"protocolVersion": "2024-11-05"},
                }
            )
            assert init_resp is not None
            assert "Private virtual display mode" in init_resp["result"]["instructions"]
            tools_resp = proxy.handle_message(
                {"jsonrpc": "2.0", "id": 2, "method": "tools/list"}
            )
            assert tools_resp is not None
            tool_names = {t["name"] for t in tools_resp["result"]["tools"]}
            assert {
                "screenshot",
                "screen_info",
                "open_chrome",
                "launch_app",
                "close_screen",
            } <= tool_names

            # Still lazy: no screen allocated before first tools/call!
            assert session_id not in backend.started

            chrome_resp = proxy.handle_message(
                {
                    "jsonrpc": "2.0",
                    "id": 3,
                    "method": "tools/call",
                    "params": {"name": "open_chrome", "arguments": {"url": url}},
                }
            )
            assert chrome_resp is not None
            chrome_data = json.loads(chrome_resp["result"]["content"][0]["text"])

            shot_resp = proxy.handle_message(
                {
                    "jsonrpc": "2.0",
                    "id": 4,
                    "method": "tools/call",
                    "params": {"name": "screenshot", "arguments": {}},
                }
            )
            assert shot_resp is not None
            shot_data = json.loads(shot_resp["result"]["content"][0]["text"])
            assert shot_data["display"] == chrome_data["display"]
            assert shot_data["indicator"] == "0"
            close_barrier.wait(timeout=10)
            proxy.close()
            return {"chrome": chrome_data, "shot": shot_data}

        res_a, res_b = await asyncio.gather(
            asyncio.to_thread(run_mcp_session, "sess-alpha", "https://a.example"),
            asyncio.to_thread(run_mcp_session, "sess-beta", "https://b.example"),
        )
        assert res_a["chrome"]["display"] != res_b["chrome"]["display"]
        assert (
            res_a["chrome"]["chrome_profile_dir"]
            != res_b["chrome"]["chrome_profile_dir"]
        )

        # Immediately after proxies closed, both screens stay alive in idle grace period
        deadline = time.monotonic() + 2.0
        screens_now = await mgr.list_screens()
        while (
            len(screens_now) != 2 or not all(s["status"] == "idle" for s in screens_now)
        ) and time.monotonic() < deadline:
            await asyncio.sleep(0.02)
            screens_now = await mgr.list_screens()
        assert len(screens_now) == 2
        assert all(s["status"] == "idle" for s in screens_now)
        assert all(s["expires_at"] is not None for s in screens_now)

        # After idle_ttl elapses, the background reaper tears both down
        await asyncio.sleep(1.5)
        assert await mgr.list_screens() == []

        await server.stop()


def test_systemd_slice_wrapping() -> None:
    cmd, env = daemon.wrap_in_systemd_slice(
        ["chromium", "--new-window"],
        {
            "DISPLAY": ":100",
            "DBUS_SESSION_BUS_ADDRESS": "unix:path=/run/user/1000/vd/d100/dbus.sock",
        },
        "virtual_display-d100.slice",
        systemd_run_bin="/bin/systemd-run",
        env_bin="/bin/env",
        host_dbus_address="unix:path=/run/user/1000/bus",
    )
    assert cmd[:6] == [
        "/bin/systemd-run",
        "--user",
        "--scope",
        "--quiet",
        "--collect",
        "--slice=virtual_display-d100.slice",
    ]
    assert "--" in cmd
    after = cmd[cmd.index("--") + 1 :]
    assert after == [
        "/bin/env",
        "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/vd/d100/dbus.sock",
        "chromium",
        "--new-window",
    ]
    # systemd-run itself sees the host user D-Bus so it can talk to systemd --user
    assert env["DBUS_SESSION_BUS_ADDRESS"] == "unix:path=/run/user/1000/bus"
    assert env["DISPLAY"] == ":100"

    # Without a slice, command and env pass through untouched
    plain_cmd, plain_env = daemon.wrap_in_systemd_slice(
        ["openbox"],
        {"DISPLAY": ":100"},
        None,
        systemd_run_bin="/bin/systemd-run",
        env_bin="/bin/env",
    )
    assert plain_cmd == ["openbox"]
    assert plain_env == {"DISPLAY": ":100"}

    # Defaults match 6G RAM / 1G swap per screen
    cfg = daemon.DaemonConfig(runtime_dir=Path("/tmp/x"), socket_path=Path("/tmp/x/s"))
    assert cfg.memory_max == "6G"
    assert cfg.memory_swap_max == "1G"


def test_openbox_and_tint2_configs() -> None:
    tint2 = (VD_DIR / "tint2rc").read_text()
    assert "task_icon = 0" in tint2
    assert "task_text = 1" in tint2
    assert "time1_format = %H:%M:%S" in tint2

    rc = (VD_DIR / "openbox/rc.xml").read_text()
    assert "<name>VirtualDisplay</name>" in rc

    themerc = (VD_DIR / "openbox/themerc").read_text()
    assert "window.active.border.color" in themerc


def main() -> int:
    test_systemd_slice_wrapping()
    test_openbox_and_tint2_configs()
    asyncio.run(test_multi_screen_isolation_and_cap())
    asyncio.run(test_socket_disconnect_and_mcp_wrapper())
    print("All virtual-display tests passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
