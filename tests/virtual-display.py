"""Unit and integration tests for homeModules/ai/virtual-display."""

from __future__ import annotations

import asyncio
import importlib.util
import json
import os
from pathlib import Path
import subprocess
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
        self.stop_delay = 0.0

    def is_display_available(self, display_number: int) -> bool:
        return True

    async def start_screen(
        self,
        slot: int,
        session_id: str,
        display_number: int,
        vnc_port: int,
    ) -> Any:
        await asyncio.sleep(0)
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
            token=f"d{display_number}-{self._next_pid}",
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
        if self.stop_delay > 0:
            time.sleep(self.stop_delay)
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
        await mgr.disconnect_client("agent-2", instance_id=s2.instance_id)
        assert s2.active_clients == 0
        assert s2.expires_at is not None

        starts_before = len(backend.started)
        stops_before = len(backend.stopped)
        reattached = await mgr.acquire("agent-2", hold=True)
        assert reattached is s2
        assert len(backend.started) == starts_before
        assert len(backend.stopped) == stops_before
        assert reattached.expires_at is None
        assert reattached.active_clients == 1

        # Disconnect agent-2 again, then acquiring agent-4 at cap evicts idle agent-2
        await mgr.disconnect_client("agent-2", instance_id=s2.instance_id)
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

    # Both isolated D-Bus and isolated XDG_RUNTIME_DIR pass through inner env
    cmd_rt, env_rt = daemon.wrap_in_systemd_slice(
        ["chromium", "--new-window"],
        {
            "DISPLAY": ":100",
            "DBUS_SESSION_BUS_ADDRESS": "unix:path=/run/user/1000/vd/d100/dbus.sock",
            "XDG_RUNTIME_DIR": "/run/user/1000/vd/d100/xdg-runtime",
        },
        "virtual_display-d100.slice",
        systemd_run_bin="/bin/systemd-run",
        env_bin="/bin/env",
        host_dbus_address="unix:path=/run/user/1000/bus",
        host_xdg_runtime_dir="/run/user/1000",
    )
    after_rt = cmd_rt[cmd_rt.index("--") + 1 :]
    assert after_rt == [
        "/bin/env",
        "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/vd/d100/dbus.sock",
        "XDG_RUNTIME_DIR=/run/user/1000/vd/d100/xdg-runtime",
        "chromium",
        "--new-window",
    ]
    assert env_rt["DBUS_SESSION_BUS_ADDRESS"] == "unix:path=/run/user/1000/bus"
    assert env_rt["XDG_RUNTIME_DIR"] == "/run/user/1000"

    cleaned = daemon.build_screen_process_env(
        {
            "PATH": "/usr/bin",
            "WAYLAND_DISPLAY": "wayland-1",
            "NIXOS_OZONE_WL": "1",
            "GDK_BACKEND": "wayland",
            "QT_QPA_PLATFORM": "wayland",
            "MOZ_ENABLE_WAYLAND": "1",
            "UMBRIEL_SOCKET": "/run/user/1000/umbriel.sock",
            "XDG_CURRENT_DESKTOP": "umbriel",
            "XAUTHORITY": "/run/user/1000/xauth",
        },
        {
            "DISPLAY": ":100",
            "XDG_SESSION_TYPE": "x11",
            "XDG_CURRENT_DESKTOP": "Openbox",
            "XDG_RUNTIME_DIR": "/tmp/d100/xdg-runtime",
            "GDK_BACKEND": "x11",
            "QT_QPA_PLATFORM": "xcb",
            "MOZ_ENABLE_WAYLAND": "0",
        },
    )
    assert "WAYLAND_DISPLAY" not in cleaned
    assert "NIXOS_OZONE_WL" not in cleaned
    assert "UMBRIEL_SOCKET" not in cleaned
    assert "XAUTHORITY" not in cleaned
    assert cleaned["DISPLAY"] == ":100"
    assert cleaned["XDG_SESSION_TYPE"] == "x11"
    assert cleaned["XDG_CURRENT_DESKTOP"] == "Openbox"
    assert cleaned["XDG_RUNTIME_DIR"] == "/tmp/d100/xdg-runtime"
    assert cleaned["GDK_BACKEND"] == "x11"
    assert cleaned["QT_QPA_PLATFORM"] == "xcb"
    assert cleaned["MOZ_ENABLE_WAYLAND"] == "0"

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

    html = (VD_DIR / "index.html").read_text()
    assert "innerHTML" not in html
    assert "textContent" in html


def test_fail_closed_vnc_password_and_pgid_termination() -> None:
    with tempfile.TemporaryDirectory(prefix="vd-sec-") as tmp:
        rt = Path(tmp)
        missing_pw = rt / "missing.rfbauth"
        cfg = daemon.DaemonConfig(
            runtime_dir=rt,
            socket_path=rt / "daemon.sock",
            vnc_password_file=missing_pw,
            gpu_mode="off",
        )
        backend = daemon.XvncScreenBackend(cfg)
        try:
            backend._build_xvnc_cmd(100, 5910, "s1", None)
            raise AssertionError("Expected fail-closed error for missing password file")
        except RuntimeError as exc:
            assert "missing or unreadable" in str(exc)

        # Spawn a launcher that forks a background sleeper and exits immediately
        pid_file = rt / "child.pid"
        launcher = subprocess.Popen(
            [
                sys.executable,
                "-c",
                (
                    "import subprocess, sys; "
                    f"p = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)']); "
                    f"open({str(pid_file)!r}, 'w').write(str(p.pid))"
                ),
            ],
            start_new_session=True,
        )
        launcher.wait(timeout=5)
        child_pid = int(pid_file.read_text().strip())
        os.kill(child_pid, 0)  # descendant is still alive after launcher exited
        daemon.terminate_process(launcher, timeout=1.0)
        stat_path = Path(f"/proc/{child_pid}/stat")
        if stat_path.exists():
            # Reparented descendants may linger briefly as zombies in minimal PID namespaces
            state = stat_path.read_text().rsplit(")", 1)[1].split()[0]
            assert state == "Z", f"Descendant still alive in state {state!r}"


async def test_concurrent_same_session_stale_disconnect_and_shutdown() -> None:
    with tempfile.TemporaryDirectory(prefix="vd-race-") as tmp:
        rt = Path(tmp)
        sock_path = rt / "daemon.sock"
        cfg = daemon.DaemonConfig(
            runtime_dir=rt,
            socket_path=sock_path,
            max_screens=4,
            idle_ttl=10.0,
            reap_interval=5.0,
        )
        backend = FakeBackend(rt)
        mgr = daemon.ScreenManager(cfg, backend)
        server = daemon.DaemonServer(mgr)
        await server.start()

        # 1. Concurrent acquisitions for the SAME session serialize to one screen
        a, b = await asyncio.gather(
            mgr.acquire("shared-sess", hold=True),
            mgr.acquire("shared-sess", hold=True),
        )
        assert a is b
        assert a.active_clients == 2
        assert backend.started.count("shared-sess") == 1

        # 2. Retiring slot stays reserved while teardown is still in flight
        backend.stop_delay = 0.2
        release_task = asyncio.create_task(mgr.release("shared-sess"))
        await asyncio.sleep(0.03)
        other = await mgr.acquire("other-sess", hold=True)
        assert other.slot != a.slot
        await release_task
        backend.stop_delay = 0.0

        # 3. Stale disconnect from an old instance_id does not affect replacement
        first = await mgr.acquire("reuse-sess", hold=True)
        await mgr.release("reuse-sess")
        second = await mgr.acquire("reuse-sess", hold=True)
        assert second.instance_id != first.instance_id
        await mgr.disconnect_client("reuse-sess", instance_id=first.instance_id)
        assert second.active_clients == 1
        assert second.expires_at is None

        # 4. DaemonServer.stop() closes open leases instead of hanging on wait_closed()
        lease = mcp_wrapper.DaemonLease(sock_path)
        acq_resp = await asyncio.to_thread(
            lease.request, {"op": "acquire", "session_id": "held-live", "hold": True}
        )
        assert acq_resp["ok"] is True
        await asyncio.wait_for(server.stop(), timeout=3.0)
        assert not sock_path.exists()
        lease.close()


async def test_mcp_revalidates_after_external_release() -> None:
    with tempfile.TemporaryDirectory(prefix="vd-reval-") as tmp:
        rt = Path(tmp)
        sock_path = rt / "daemon.sock"
        cfg = daemon.DaemonConfig(
            runtime_dir=rt,
            socket_path=sock_path,
            max_screens=4,
            idle_ttl=10.0,
            reap_interval=5.0,
        )
        backend = FakeBackend(rt)
        mgr = daemon.ScreenManager(cfg, backend)
        server = daemon.DaemonServer(mgr)
        await server.start()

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
        resp = {"jsonrpc": "2.0", "id": req_id, "result": {"protocolVersion": "2024-11-05", "capabilities": {"tools": {}}, "serverInfo": {"name": "fake", "version": "1"}}}
    elif method == "tools/list":
        resp = {"jsonrpc": "2.0", "id": req_id, "result": {"tools": [{"name": "screenshot", "inputSchema": {"type": "object"}}]}}
    elif method == "tools/call":
        resp = {"jsonrpc": "2.0", "id": req_id, "result": {"content": [{"type": "text", "text": json.dumps({"display": os.environ.get("DISPLAY")})}]}}
    else:
        continue
    sys.stdout.write(json.dumps(resp) + "\\n")
    sys.stdout.flush()
""".lstrip()
        )

        proxy = mcp_wrapper.DesktopMcpProxy(
            socket_path=sock_path,
            backend_cmd=[sys.executable, str(fake_mcp)],
            session_id="reval-sess",
        )
        try:
            r1 = await asyncio.to_thread(
                proxy.handle_message,
                {
                    "jsonrpc": "2.0",
                    "id": 1,
                    "method": "tools/call",
                    "params": {"name": "screenshot", "arguments": {}},
                },
            )
            assert r1 is not None
            disp1 = json.loads(r1["result"]["content"][0]["text"])["display"]

            # Externally release reval-sess and let another session take its slot
            await mgr.release("reval-sess")
            blocker = await mgr.acquire("blocker-sess", hold=True)
            assert blocker.display == disp1

            # Next MCP call must detect replacement, reacquire a hold on a new display,
            # and restart the backend with the new DISPLAY!
            r2 = await asyncio.to_thread(
                proxy.handle_message,
                {
                    "jsonrpc": "2.0",
                    "id": 2,
                    "method": "tools/call",
                    "params": {"name": "screenshot", "arguments": {}},
                },
            )
            assert r2 is not None
            disp2 = json.loads(r2["result"]["content"][0]["text"])["display"]
            assert disp2 != disp1
            live = await mgr.get(session_id="reval-sess")
            assert live is not None
            assert live.display == disp2
            assert live.active_clients == 1
        finally:
            proxy.close()
            await server.stop()


def main() -> int:
    test_systemd_slice_wrapping()
    test_openbox_and_tint2_configs()
    test_fail_closed_vnc_password_and_pgid_termination()
    asyncio.run(test_multi_screen_isolation_and_cap())
    asyncio.run(test_concurrent_same_session_stale_disconnect_and_shutdown())
    asyncio.run(test_socket_disconnect_and_mcp_wrapper())
    asyncio.run(test_mcp_revalidates_after_external_release())
    print("All virtual-display tests passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
