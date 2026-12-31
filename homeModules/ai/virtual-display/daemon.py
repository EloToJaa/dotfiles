#!/usr/bin/env python3
"""Per-session virtual X11 display daemon and CLI for AI agents.

Manages up to 40 isolated TigerVNC (Xvnc) displays with Openbox, tint2, feh,
optional per-screen AT-SPI/D-Bus accessibility, and dedicated Chrome profiles.
Screens stay alive while held by a connected client and persist for a
configurable grace period (default 30 minutes) after the last client disconnects.
"""

from __future__ import annotations

import argparse
import asyncio
from dataclasses import dataclass, field
import glob
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import socket
import struct
import subprocess
import sys
import time
from typing import Any, Protocol
import uuid

DEFAULT_WIDTH = 1440
DEFAULT_HEIGHT = 900
DEFAULT_DEPTH = 24
DEFAULT_BASE_DISPLAY = 100
DEFAULT_BASE_VNC_PORT = 5910
DEFAULT_MAX_SCREENS = 40
DEFAULT_IDLE_TTL = 1800
DEFAULT_REAP_INTERVAL = 5.0
DEFAULT_MEMORY_MAX = "6G"
DEFAULT_MEMORY_SWAP_MAX = "1G"
TINT2_BAR_HEIGHT = 30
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


def build_screen_process_env(
    base_env: dict[str, str],
    screen_env: dict[str, str],
    extra_env: dict[str, str] | None = None,
) -> dict[str, str]:
    env = dict(base_env)
    for var in STRIPPED_HOST_SESSION_VARS:
        env.pop(var, None)
    env.update(screen_env)
    if extra_env:
        env.update(extra_env)
    return env


def default_runtime_dir() -> Path:
    env_dir = os.environ.get("VIRTUAL_DISPLAY_RUNTIME_DIR")
    if env_dir:
        return Path(env_dir)
    xdg_runtime = os.environ.get("XDG_RUNTIME_DIR")
    if xdg_runtime:
        return Path(xdg_runtime) / "virtual-display"
    return Path(f"/tmp/virtual-display-{os.getuid()}")


def default_socket_path() -> Path:
    env_sock = os.environ.get("VIRTUAL_DISPLAY_SOCKET")
    if env_sock:
        return Path(env_sock)
    return default_runtime_dir() / "daemon.sock"


def detect_render_nodes() -> list[str]:
    nodes: list[str] = []
    for path in sorted(glob.glob("/dev/dri/renderD*")):
        if os.access(path, os.R_OK | os.W_OK):
            nodes.append(path)
    return nodes


def xvnc_supports_rendernode(xvnc_bin: str) -> bool:
    try:
        proc = subprocess.run(
            [xvnc_bin, "-help"],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            timeout=5,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return False
    return "-rendernode" in proc.stdout


def display_socket_in_use(display_num: int) -> bool:
    lock_path = Path(f"/tmp/.X{display_num}-lock")
    sock_path = Path(f"/tmp/.X11-unix/X{display_num}")
    if lock_path.exists():
        try:
            pid = int(lock_path.read_text().strip())
            os.kill(pid, 0)
            return True
        except (ValueError, ProcessLookupError, PermissionError, OSError):
            try:
                lock_path.unlink(missing_ok=True)
            except OSError:
                return True
    if sock_path.exists():
        try:
            sock_path.unlink(missing_ok=True)
        except OSError:
            return True
    return False


def _pgid_alive(pgid: int) -> bool:
    try:
        os.killpg(pgid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except OSError:
        return False


def terminate_process(proc: subprocess.Popen[Any], timeout: float = 2.0) -> None:
    pgid = proc.pid
    proc.poll()
    if proc.returncode is not None and not _pgid_alive(pgid):
        return
    try:
        os.killpg(pgid, signal.SIGTERM)
    except ProcessLookupError:
        proc.poll()
        return
    except OSError:
        if proc.poll() is None:
            try:
                proc.terminate()
            except OSError:
                return
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        proc.poll()
        if proc.returncode is not None and not _pgid_alive(pgid):
            return
        time.sleep(0.05)
    proc.poll()
    if proc.returncode is not None and not _pgid_alive(pgid):
        return
    try:
        os.killpg(pgid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    except OSError:
        if proc.poll() is None:
            try:
                proc.kill()
            except OSError:
                pass
    try:
        proc.wait(timeout=1.0)
    except subprocess.SubprocessError:
        pass
    kill_deadline = time.monotonic() + 0.5
    while _pgid_alive(pgid) and time.monotonic() < kill_deadline:
        time.sleep(0.02)


@dataclass
class DaemonConfig:
    runtime_dir: Path
    socket_path: Path
    width: int = DEFAULT_WIDTH
    height: int = DEFAULT_HEIGHT
    depth: int = DEFAULT_DEPTH
    base_display: int = DEFAULT_BASE_DISPLAY
    base_vnc_port: int = DEFAULT_BASE_VNC_PORT
    max_screens: int = DEFAULT_MAX_SCREENS
    idle_ttl: float = DEFAULT_IDLE_TTL
    reap_interval: float = DEFAULT_REAP_INTERVAL
    gpu_mode: str = "auto"
    accessibility: bool = True
    vnc_password_file: Path | None = None
    novnc_dir: Path | None = None
    portal_html: Path | None = None
    novnc_base_url: str | None = None
    openbox_config: Path | None = None
    openbox_data_dir: Path | None = None
    tint2_config: Path | None = None
    wallpaper: Path | None = None
    xvnc_bin: str = "Xvnc"
    openbox_bin: str = "openbox"
    tint2_bin: str = "tint2"
    feh_bin: str = "feh"
    dbus_daemon_bin: str = "dbus-daemon"
    at_spi_bus_launcher_bin: str = "at-spi-bus-launcher"
    at_spi_registryd_bin: str = "at-spi2-registryd"
    chrome_bin: str = "chromium"
    chrome_extra_args: list[str] = field(default_factory=list)
    openssl_bin: str = "openssl"
    silent_viewer: bool = True
    memory_max: str | None = DEFAULT_MEMORY_MAX
    memory_swap_max: str | None = DEFAULT_MEMORY_SWAP_MAX
    systemd_run_bin: str = "systemd-run"
    systemctl_bin: str = "systemctl"
    env_bin: str = "env"


@dataclass
class ScreenInstance:
    slot: int
    session_id: str
    display_number: int
    vnc_port: int
    token: str
    width: int
    height: int
    gpu: bool
    render_node: str | None
    screen_dir: Path
    chrome_profile_dir: Path
    env: dict[str, str]
    created_at: float
    instance_id: str = field(default_factory=lambda: uuid.uuid4().hex)
    active_clients: int = 0
    disconnected_at: float | None = None
    expires_at: float | None = None
    processes: list[subprocess.Popen[Any]] = field(default_factory=list)
    app_processes: list[subprocess.Popen[Any]] = field(default_factory=list)
    xvnc_proc: subprocess.Popen[Any] | None = None
    viewer_task: asyncio.Task[None] | None = None
    slice_name: str | None = None
    memory_max: str | None = None
    memory_swap_max: str | None = None

    @property
    def display(self) -> str:
        return f":{self.display_number}"

    def is_alive(self) -> bool:
        if self.xvnc_proc is None:
            return True
        return self.xvnc_proc.poll() is None

    def to_dict(self, novnc_base_url: str | None = None) -> dict[str, Any]:
        now = time.time()
        expires_in = None
        if self.expires_at is not None:
            expires_in = max(0.0, self.expires_at - now)
        vnc_path = (
            f"vnc.html?autoconnect=1&resize=scale"
            f"&path=websockify%3Ftoken%3D{self.token}"
        )
        novnc_url = (
            f"{novnc_base_url.rstrip('/')}/{vnc_path}" if novnc_base_url else None
        )
        novnc_view_only_url = (
            f"{novnc_base_url.rstrip('/')}/{vnc_path}&view_only=1"
            if novnc_base_url
            else None
        )
        return {
            "slot": self.slot,
            "instance_id": self.instance_id,
            "session_id": self.session_id,
            "display": self.display,
            "display_number": self.display_number,
            "vnc_port": self.vnc_port,
            "vnc_url": f"vnc://127.0.0.1:{self.vnc_port}",
            "token": self.token,
            "novnc_url": novnc_url,
            "novnc_view_only_url": novnc_view_only_url,
            "width": self.width,
            "height": self.height,
            "gpu": self.gpu,
            "render_node": self.render_node,
            "slice": self.slice_name,
            "memory_max": self.memory_max,
            "memory_swap_max": self.memory_swap_max,
            "chrome_profile_dir": str(self.chrome_profile_dir),
            "env": dict(self.env),
            "status": "active" if self.active_clients > 0 else "idle",
            "active_clients": self.active_clients,
            "created_at": self.created_at,
            "disconnected_at": self.disconnected_at,
            "expires_at": self.expires_at,
            "expires_in_seconds": (
                round(expires_in, 1) if expires_in is not None else None
            ),
        }


class ScreenBackend(Protocol):
    gpu_available: bool
    render_node: str | None

    async def start_screen(
        self,
        slot: int,
        session_id: str,
        display_number: int,
        vnc_port: int,
    ) -> ScreenInstance: ...

    def stop_screen(self, screen: ScreenInstance) -> None: ...

    def launch_app(
        self,
        screen: ScreenInstance,
        command: list[str],
        cwd: str | None = None,
        extra_env: dict[str, str] | None = None,
    ) -> int: ...

    def launch_chrome(
        self,
        screen: ScreenInstance,
        url: str | None = None,
        extra_args: list[str] | None = None,
    ) -> int: ...

    def is_display_available(self, display_number: int) -> bool: ...


def _bitrev_byte(value: int) -> int:
    out = 0
    for bit in range(8):
        if value & (1 << bit):
            out |= 1 << (7 - bit)
    return out


def _des_ecb(
    openssl_bin: str, key8: bytes, data: bytes, *, decrypt: bool = False
) -> bytes:
    cmd = [
        openssl_bin,
        "enc",
        "-des-ecb",
        "-nopad",
        "-K",
        key8.hex(),
        "-provider",
        "legacy",
        "-provider",
        "default",
    ]
    if decrypt:
        cmd.insert(2, "-d")
    proc = subprocess.run(
        cmd,
        input=data,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=5,
        check=True,
    )
    return proc.stdout


def vnc_auth_response(openssl_bin: str, password_file: Path, challenge: bytes) -> bytes:
    fixed_key = bytes(_bitrev_byte(b) for b in bytes([23, 82, 107, 6, 35, 78, 88, 7]))
    obfuscated = password_file.read_bytes()[:8].ljust(8, b"\x00")
    pw8 = _des_ecb(openssl_bin, fixed_key, obfuscated, decrypt=True)
    vnc_key = bytes(_bitrev_byte(b) for b in pw8)
    return _des_ecb(openssl_bin, vnc_key, challenge, decrypt=False)


async def _run_silent_vnc_viewer(
    vnc_port: int,
    *,
    password_file: Path | None,
    openssl_bin: str,
) -> None:
    """Keep a minimal shared RFB connection open so Xvnc does not throttle to 1 FPS."""
    while True:
        writer: asyncio.StreamWriter | None = None
        try:
            reader, writer = await asyncio.open_connection("127.0.0.1", vnc_port)
            version = await reader.readexactly(12)
            if not version.startswith(b"RFB "):
                return
            writer.write(b"RFB 003.008\n")
            await writer.drain()

            num_types = (await reader.readexactly(1))[0]
            if num_types == 0:
                return
            sec_types = await reader.readexactly(num_types)
            if 1 in sec_types:
                writer.write(b"\x01")
                await writer.drain()
            elif (
                2 in sec_types and password_file is not None and password_file.exists()
            ):
                writer.write(b"\x02")
                await writer.drain()
                challenge = await reader.readexactly(16)
                response = await asyncio.to_thread(
                    vnc_auth_response, openssl_bin, password_file, challenge
                )
                writer.write(response)
                await writer.drain()
            else:
                return

            (sec_result,) = struct.unpack("!I", await reader.readexactly(4))
            if sec_result != 0:
                return

            # ClientInit: shared-flag = 1
            writer.write(b"\x01")
            await writer.drain()

            # ServerInit: 24 bytes header + name_len bytes
            server_init = await reader.readexactly(24)
            (name_len,) = struct.unpack("!I", server_init[20:24])
            if name_len:
                await reader.readexactly(name_len)

            # Request Raw encoding only (minimal protocol parsing)
            writer.write(struct.pack("!BBHi", 2, 0, 1, 0))
            # Continuous 1x1 incremental update loop keeps Xvnc frame pacing active
            req_1x1 = struct.pack("!BBHHHH", 3, 1, 0, 0, 1, 1)
            writer.write(req_1x1)
            await writer.drain()

            while True:
                msg_type = (await reader.readexactly(1))[0]
                if msg_type == 0:
                    _, num_rects = struct.unpack("!BH", await reader.readexactly(3))
                    for _ in range(num_rects):
                        _, _, w, h, encoding = struct.unpack(
                            "!HHHHi", await reader.readexactly(12)
                        )
                        if encoding == 0:
                            await reader.readexactly(w * h * 4)
                    await asyncio.sleep(0.05)
                    writer.write(req_1x1)
                    await writer.drain()
                elif msg_type == 1:
                    _, _, num_colors = struct.unpack(
                        "!BHH", await reader.readexactly(5)
                    )
                    await reader.readexactly(num_colors * 6)
                elif msg_type == 2:
                    continue
                elif msg_type == 3:
                    _, text_len = struct.unpack("!3sI", await reader.readexactly(7))
                    await reader.readexactly(text_len)
                else:
                    break
        except asyncio.CancelledError:
            raise
        except (OSError, asyncio.IncompleteReadError, subprocess.SubprocessError):
            await asyncio.sleep(0.5)
        finally:
            if writer is not None:
                writer.close()
                try:
                    await writer.wait_closed()
                except OSError:
                    pass


def systemd_user_available(systemctl_bin: str, systemd_run_bin: str) -> bool:
    if not shutil.which(systemctl_bin) or not shutil.which(systemd_run_bin):
        return False
    try:
        proc = subprocess.run(
            [systemctl_bin, "--user", "show-environment"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return False
    return proc.returncode == 0


def wrap_in_systemd_slice(
    cmd: list[str],
    env: dict[str, str],
    slice_name: str | None,
    *,
    systemd_run_bin: str,
    env_bin: str,
    host_dbus_address: str | None = None,
    host_xdg_runtime_dir: str | None = None,
) -> tuple[list[str], dict[str, str]]:
    """Run cmd inside a systemd user cgroup slice without breaking isolated D-Bus."""
    if not slice_name:
        return cmd, env

    spawn_env = dict(env)
    inner_env_overrides: list[str] = []
    for var, host_value in (
        ("DBUS_SESSION_BUS_ADDRESS", host_dbus_address),
        ("XDG_RUNTIME_DIR", host_xdg_runtime_dir),
    ):
        screen_value = spawn_env.get(var)
        if screen_value is not None and screen_value != host_value:
            inner_env_overrides.append(f"{var}={screen_value}")
            if host_value:
                spawn_env[var] = host_value
            else:
                spawn_env.pop(var, None)

    wrapped = [
        systemd_run_bin,
        "--user",
        "--scope",
        "--quiet",
        "--collect",
        f"--slice={slice_name}",
        "--",
    ]
    if inner_env_overrides:
        wrapped.append(env_bin)
        wrapped.extend(inner_env_overrides)
    wrapped.extend(cmd)
    return wrapped, spawn_env


class XvncScreenBackend:
    """Real TigerVNC + Openbox + tint2 + feh + AT-SPI screen backend."""

    def __init__(self, config: DaemonConfig) -> None:
        self.config = config
        self._supports_rendernode = xvnc_supports_rendernode(config.xvnc_bin)
        nodes = detect_render_nodes() if config.gpu_mode != "off" else []
        self.render_node: str | None = (
            nodes[0] if (nodes and self._supports_rendernode) else None
        )
        self.gpu_available: bool = self.render_node is not None
        self._host_dbus_address: str | None = os.environ.get("DBUS_SESSION_BUS_ADDRESS")
        self._host_xdg_runtime_dir: str | None = os.environ.get("XDG_RUNTIME_DIR")
        self._use_systemd_slices: bool = (
            config.memory_max is not None or config.memory_swap_max is not None
        ) and systemd_user_available(config.systemctl_bin, config.systemd_run_bin)

    def _configure_slice(self, display_number: int) -> str | None:
        if not self._use_systemd_slices:
            return None
        cfg = self.config
        slice_name = f"virtual_display-d{display_number}.slice"
        props = ["MemoryAccounting=yes"]
        if cfg.memory_max:
            props.append(f"MemoryMax={cfg.memory_max}")
        if cfg.memory_swap_max:
            props.append(f"MemorySwapMax={cfg.memory_swap_max}")
        try:
            proc = subprocess.run(
                [
                    cfg.systemctl_bin,
                    "--user",
                    "set-property",
                    "--runtime",
                    slice_name,
                    *props,
                ],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=5,
                check=False,
            )
            if proc.returncode == 0:
                return slice_name
        except (OSError, subprocess.SubprocessError):
            pass
        return None

    def _stop_slice(self, slice_name: str | None) -> None:
        if not slice_name:
            return
        try:
            subprocess.run(
                [self.config.systemctl_bin, "--user", "stop", slice_name],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=5,
                check=False,
            )
        except (OSError, subprocess.SubprocessError):
            pass

    def is_display_available(self, display_number: int) -> bool:
        return not display_socket_in_use(display_number)

    def _build_xvnc_cmd(
        self,
        display_number: int,
        vnc_port: int,
        session_id: str,
        render_node: str | None,
    ) -> list[str]:
        cfg = self.config
        cmd = [
            cfg.xvnc_bin,
            f":{display_number}",
            "-geometry",
            f"{cfg.width}x{cfg.height}",
            "-depth",
            str(cfg.depth),
            "-localhost",
            "-rfbport",
            str(vnc_port),
            "-AlwaysShared",
            "-AcceptSetDesktopSize=0",
            "-nolisten",
            "tcp",
            "-desktop",
            f"Agent :{display_number} ({session_id[:24]})",
        ]
        if cfg.vnc_password_file is not None:
            if not cfg.vnc_password_file.is_file() or not os.access(
                cfg.vnc_password_file, os.R_OK
            ):
                raise RuntimeError(
                    f"Configured VNC password file is missing or unreadable: {cfg.vnc_password_file}"
                )
            cmd.extend(
                [
                    "-SecurityTypes",
                    "VncAuth",
                    "-PasswordFile",
                    str(cfg.vnc_password_file),
                ]
            )
        else:
            cmd.extend(["-SecurityTypes", "None"])
        if self._supports_rendernode:
            cmd.extend(["-rendernode", render_node or ""])
        return cmd

    async def _spawn_xvnc(
        self,
        display_number: int,
        vnc_port: int,
        session_id: str,
        log_path: Path,
        render_node: str | None,
        slice_name: str | None,
    ) -> subprocess.Popen[Any] | None:
        cmd = self._build_xvnc_cmd(display_number, vnc_port, session_id, render_node)
        wrapped_cmd, spawn_env = wrap_in_systemd_slice(
            cmd,
            os.environ.copy(),
            slice_name,
            systemd_run_bin=self.config.systemd_run_bin,
            env_bin=self.config.env_bin,
            host_dbus_address=self._host_dbus_address,
            host_xdg_runtime_dir=self._host_xdg_runtime_dir,
        )
        with log_path.open("ab") as log_file:
            proc = subprocess.Popen(
                wrapped_cmd,
                stdin=subprocess.DEVNULL,
                stdout=log_file,
                stderr=subprocess.STDOUT,
                env=spawn_env,
                start_new_session=True,
            )
        sock_path = Path(f"/tmp/.X11-unix/X{display_number}")
        deadline = time.monotonic() + 8.0
        while time.monotonic() < deadline:
            if proc.poll() is not None:
                return None
            if sock_path.exists():
                return proc
            await asyncio.sleep(0.05)
        terminate_process(proc)
        return None

    async def _wait_for_path(
        self, path: Path, proc: subprocess.Popen[Any], timeout: float = 5.0
    ) -> bool:
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if proc.poll() is not None:
                return False
            if path.exists():
                return True
            await asyncio.sleep(0.05)
        return False

    def _spawn(
        self,
        cmd: list[str],
        env: dict[str, str],
        log_path: Path,
        cwd: str | None = None,
        slice_name: str | None = None,
    ) -> subprocess.Popen[Any]:
        wrapped_cmd, spawn_env = wrap_in_systemd_slice(
            cmd,
            env,
            slice_name,
            systemd_run_bin=self.config.systemd_run_bin,
            env_bin=self.config.env_bin,
            host_dbus_address=self._host_dbus_address,
            host_xdg_runtime_dir=self._host_xdg_runtime_dir,
        )
        with log_path.open("ab") as log_file:
            return subprocess.Popen(
                wrapped_cmd,
                stdin=subprocess.DEVNULL,
                stdout=log_file,
                stderr=subprocess.STDOUT,
                env=spawn_env,
                cwd=cwd,
                start_new_session=True,
            )

    async def start_screen(
        self,
        slot: int,
        session_id: str,
        display_number: int,
        vnc_port: int,
    ) -> ScreenInstance:
        cfg = self.config
        screen_dir = cfg.runtime_dir / "screens" / f"d{display_number}"
        profile_dir = cfg.runtime_dir / "profiles" / f"d{display_number}"
        shutil.rmtree(screen_dir, ignore_errors=True)
        shutil.rmtree(profile_dir, ignore_errors=True)
        screen_dir.mkdir(parents=True, exist_ok=True)
        profile_dir.mkdir(parents=True, exist_ok=True)

        slice_name = self._configure_slice(display_number)
        xvnc_log = screen_dir / "xvnc.log"
        used_render_node = self.render_node
        xvnc_proc = await self._spawn_xvnc(
            display_number, vnc_port, session_id, xvnc_log, used_render_node, slice_name
        )
        if xvnc_proc is None and used_render_node is not None:
            used_render_node = None
            xvnc_proc = await self._spawn_xvnc(
                display_number, vnc_port, session_id, xvnc_log, None, slice_name
            )
        if xvnc_proc is None:
            log_tail = ""
            if xvnc_log.is_file():
                try:
                    log_tail = xvnc_log.read_text(errors="replace")[-2000:].strip()
                except OSError:
                    log_tail = ""
            self._stop_slice(slice_name)
            shutil.rmtree(profile_dir, ignore_errors=True)
            detail = f": {log_tail}" if log_tail else f"; check {xvnc_log}"
            raise RuntimeError(f"Failed to start Xvnc on :{display_number}{detail}")

        display = f":{display_number}"
        xdg_runtime_dir = screen_dir / "xdg-runtime"
        xdg_runtime_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(xdg_runtime_dir, 0o700)
        screen_env: dict[str, str] = {
            "DISPLAY": display,
            "XDG_SESSION_TYPE": "x11",
            "XDG_CURRENT_DESKTOP": "Openbox",
            "XDG_RUNTIME_DIR": str(xdg_runtime_dir),
            "GDK_BACKEND": "x11",
            "QT_QPA_PLATFORM": "xcb",
            "MOZ_ENABLE_WAYLAND": "0",
            "SDL_VIDEODRIVER": "x11",
            "GTK_USE_PORTAL": "0",
            "VIRTUAL_DISPLAY_SESSION": session_id,
            "VIRTUAL_DISPLAY_CHROME_PROFILE": str(profile_dir),
            "VIRTUAL_DISPLAY_SOCKET": str(cfg.socket_path),
        }
        if used_render_node is None:
            screen_env["LIBGL_ALWAYS_SOFTWARE"] = "1"

        processes: list[subprocess.Popen[Any]] = []
        base_env = build_screen_process_env(dict(os.environ), screen_env)

        try:
            if cfg.accessibility:
                dbus_sock = screen_dir / "dbus.sock"
                dbus_addr = f"unix:path={dbus_sock}"
                dbus_proc = self._spawn(
                    [
                        cfg.dbus_daemon_bin,
                        "--session",
                        "--nofork",
                        "--nopidfile",
                        f"--address={dbus_addr}",
                    ],
                    base_env,
                    screen_dir / "dbus.log",
                    slice_name=slice_name,
                )
                processes.append(dbus_proc)
                if not await self._wait_for_path(dbus_sock, dbus_proc):
                    raise RuntimeError(
                        f"Isolated D-Bus daemon failed to become ready for {display}"
                    )
                screen_env["DBUS_SESSION_BUS_ADDRESS"] = dbus_addr
                screen_env["GTK_A11Y"] = "atspi"
                screen_env["QT_LINUX_ACCESSIBILITY_ALWAYS_ON"] = "1"
                base_env.update(screen_env)
                at_spi_bus = self._spawn(
                    [cfg.at_spi_bus_launcher_bin, "--launch-immediately"],
                    base_env,
                    screen_dir / "at-spi-bus.log",
                    slice_name=slice_name,
                )
                processes.append(at_spi_bus)
                await asyncio.sleep(0.15)
                at_spi_reg = self._spawn(
                    [cfg.at_spi_registryd_bin, "--use-gnome-session"],
                    base_env,
                    screen_dir / "at-spi-registry.log",
                    slice_name=slice_name,
                )
                processes.append(at_spi_reg)

            ob_env = base_env.copy()
            if cfg.openbox_data_dir is not None:
                existing_xdg = ob_env.get(
                    "XDG_DATA_DIRS", "/usr/local/share:/usr/share"
                )
                ob_env["XDG_DATA_DIRS"] = f"{cfg.openbox_data_dir}:{existing_xdg}"
            ob_cmd = [cfg.openbox_bin]
            if cfg.openbox_config is not None:
                ob_cmd.extend(["--config-file", str(cfg.openbox_config)])
            processes.append(
                self._spawn(
                    ob_cmd, ob_env, screen_dir / "openbox.log", slice_name=slice_name
                )
            )

            await asyncio.sleep(0.15)

            if cfg.wallpaper is not None and cfg.wallpaper.exists():
                try:
                    subprocess.run(
                        [cfg.feh_bin, "--no-fehbg", "--bg-fill", str(cfg.wallpaper)],
                        env=base_env,
                        stdin=subprocess.DEVNULL,
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        timeout=5,
                        check=False,
                    )
                except (OSError, subprocess.SubprocessError):
                    pass

            tint2_cmd = [cfg.tint2_bin]
            if cfg.tint2_config is not None:
                tint2_cmd.extend(["-c", str(cfg.tint2_config)])
            processes.append(
                self._spawn(
                    tint2_cmd, base_env, screen_dir / "tint2.log", slice_name=slice_name
                )
            )
        except BaseException:
            for proc in reversed(processes):
                terminate_process(proc, timeout=1.5)
            terminate_process(xvnc_proc, timeout=2.0)
            self._stop_slice(slice_name)
            shutil.rmtree(screen_dir, ignore_errors=True)
            shutil.rmtree(profile_dir, ignore_errors=True)
            raise

        return ScreenInstance(
            slot=slot,
            session_id=session_id,
            display_number=display_number,
            vnc_port=vnc_port,
            token=f"d{display_number}-{secrets.token_urlsafe(12)}",
            width=cfg.width,
            height=cfg.height,
            gpu=used_render_node is not None,
            render_node=used_render_node,
            screen_dir=screen_dir,
            chrome_profile_dir=profile_dir,
            env=screen_env,
            created_at=time.time(),
            processes=processes,
            xvnc_proc=xvnc_proc,
            slice_name=slice_name,
            memory_max=cfg.memory_max if slice_name else None,
            memory_swap_max=cfg.memory_swap_max if slice_name else None,
            viewer_task=(
                asyncio.create_task(
                    _run_silent_vnc_viewer(
                        vnc_port,
                        password_file=cfg.vnc_password_file,
                        openssl_bin=cfg.openssl_bin,
                    )
                )
                if cfg.silent_viewer
                else None
            ),
        )

    def stop_screen(self, screen: ScreenInstance) -> None:
        for proc in reversed(screen.app_processes):
            terminate_process(proc, timeout=1.5)
        for proc in reversed(screen.processes):
            terminate_process(proc, timeout=1.5)
        if screen.xvnc_proc is not None:
            terminate_process(screen.xvnc_proc, timeout=2.0)
        self._stop_slice(screen.slice_name)
        shutil.rmtree(screen.screen_dir, ignore_errors=True)
        shutil.rmtree(screen.chrome_profile_dir, ignore_errors=True)

    def launch_app(
        self,
        screen: ScreenInstance,
        command: list[str],
        cwd: str | None = None,
        extra_env: dict[str, str] | None = None,
    ) -> int:
        if not command:
            raise ValueError("command must not be empty")
        env = build_screen_process_env(dict(os.environ), screen.env, extra_env)
        proc = self._spawn(
            command,
            env,
            screen.screen_dir / "apps.log",
            cwd=cwd,
            slice_name=screen.slice_name,
        )
        screen.app_processes.append(proc)
        return proc.pid

    def launch_chrome(
        self,
        screen: ScreenInstance,
        url: str | None = None,
        extra_args: list[str] | None = None,
    ) -> int:
        cfg = self.config
        win_height = max(200, screen.height - TINT2_BAR_HEIGHT)
        cmd = [
            cfg.chrome_bin,
            "--ozone-platform=x11",
            f"--user-data-dir={screen.chrome_profile_dir}",
            "--no-first-run",
            "--no-default-browser-check",
            "--password-store=basic",
            "--disable-dev-shm-usage",
            "--disable-background-networking",
            "--disable-sync",
            "--metrics-recording-only",
            "--force-renderer-accessibility",
            "--window-position=0,0",
            f"--window-size={screen.width},{win_height}",
            "--new-window",
        ]
        if not screen.gpu:
            cmd.append("--disable-gpu")
        cmd.extend(cfg.chrome_extra_args)
        if extra_args:
            cmd.extend(extra_args)
        if url:
            cmd.append(url)
        return self.launch_app(screen, cmd)


class ScreenManager:
    """Tracks up to max_screens private sessions, VNC tokens, and idle expiry."""

    def __init__(self, config: DaemonConfig, backend: ScreenBackend) -> None:
        self.config = config
        self.backend = backend
        self._lock = asyncio.Lock()
        self._screens_by_session: dict[str, ScreenInstance] = {}
        self._reserved_slots: set[int] = set()
        self._pending_startups: dict[str, asyncio.Future[ScreenInstance]] = {}
        self.tokens_dir = config.runtime_dir / "tokens"
        self.web_dir = config.runtime_dir / "web"

    def prepare_runtime(self) -> None:
        self.config.runtime_dir.mkdir(parents=True, exist_ok=True)
        os.chmod(self.config.runtime_dir, 0o700)
        self.tokens_dir.mkdir(parents=True, exist_ok=True)
        os.chmod(self.tokens_dir, 0o700)
        self.web_dir.mkdir(parents=True, exist_ok=True)
        for token_file in self.tokens_dir.iterdir():
            if token_file.is_file() or token_file.is_symlink():
                token_file.unlink(missing_ok=True)
        self._setup_web_dir()
        self._write_screens_manifest()

    def _setup_web_dir(self) -> None:
        if self.config.novnc_dir is not None and self.config.novnc_dir.is_dir():
            for entry in self.config.novnc_dir.iterdir():
                target = self.web_dir / entry.name
                if target.is_symlink() or target.exists():
                    if target.is_dir() and not target.is_symlink():
                        shutil.rmtree(target)
                    else:
                        target.unlink()
                target.symlink_to(entry)
        if self.config.portal_html is not None and self.config.portal_html.is_file():
            index_path = self.web_dir / "index.html"
            if index_path.is_symlink() or index_path.exists():
                index_path.unlink()
            index_path.symlink_to(self.config.portal_html)

    def _write_token(self, screen: ScreenInstance) -> None:
        token_path = self.tokens_dir / screen.token
        # Stage outside tokens_dir so websockify's TokenFile directory scan never reads a partial tmp file.
        tmp_path = self.config.runtime_dir / f".token-{screen.token}.tmp"
        tmp_path.write_text(f"{screen.token}: 127.0.0.1:{screen.vnc_port}\n")
        tmp_path.replace(token_path)

    def _remove_token(self, screen: ScreenInstance) -> None:
        (self.tokens_dir / screen.token).unlink(missing_ok=True)

    def _write_screens_manifest(self) -> None:
        payload = {
            "updated_at": time.time(),
            "max_screens": self.config.max_screens,
            "idle_ttl_seconds": self.config.idle_ttl,
            "gpu_available": self.backend.gpu_available,
            "render_node": self.backend.render_node,
            "memory_max": self.config.memory_max,
            "memory_swap_max": self.config.memory_swap_max,
            "screens": [
                screen.to_dict(self.config.novnc_base_url)
                for screen in sorted(
                    self._screens_by_session.values(),
                    key=lambda item: item.display_number,
                )
            ],
        }
        manifest_path = self.web_dir / "screens.json"
        tmp_path = self.web_dir / ".screens.json.tmp"
        tmp_path.write_text(json.dumps(payload, indent=2) + "\n")
        tmp_path.replace(manifest_path)

    def _find_free_slot_locked(self) -> int | None:
        used_slots = self._reserved_slots | {
            screen.slot for screen in self._screens_by_session.values()
        }
        for slot in range(self.config.max_screens):
            if slot in used_slots:
                continue
            display_number = self.config.base_display + slot
            if self.backend.is_display_available(display_number):
                return slot
        return None

    def _evict_oldest_idle_locked(self) -> ScreenInstance | None:
        idle = [
            screen
            for screen in self._screens_by_session.values()
            if screen.active_clients == 0
        ]
        if not idle:
            return None
        victim = min(idle, key=lambda s: s.expires_at or s.created_at)
        self._screens_by_session.pop(victim.session_id, None)
        self._remove_token(victim)
        return victim

    def _cancel_viewer(self, screen: ScreenInstance) -> None:
        if screen.viewer_task is not None and not screen.viewer_task.done():
            screen.viewer_task.cancel()

    def _destroy_screen_sync(self, screen: ScreenInstance) -> None:
        self._remove_token(screen)
        self.backend.stop_screen(screen)

    async def acquire(
        self,
        session_id: str | None = None,
        *,
        hold: bool = True,
    ) -> ScreenInstance:
        sid = (session_id or "").strip() or uuid.uuid4().hex[:12]

        while True:
            evicted: ScreenInstance | None = None
            stale: ScreenInstance | None = None
            slot: int | None = None
            pending_fut: asyncio.Future[ScreenInstance] | None = None
            startup_fut: asyncio.Future[ScreenInstance] | None = None

            async with self._lock:
                pending_fut = self._pending_startups.get(sid)
                if pending_fut is None:
                    existing = self._screens_by_session.get(sid)
                    if existing is not None:
                        if existing.is_alive():
                            if hold:
                                existing.active_clients += 1
                                existing.disconnected_at = None
                                existing.expires_at = None
                            elif existing.active_clients == 0:
                                existing.expires_at = time.time() + self.config.idle_ttl
                            self._write_screens_manifest()
                            return existing
                        stale = self._screens_by_session.pop(sid)
                        self._remove_token(stale)
                        self._reserved_slots.add(stale.slot)
                        self._write_screens_manifest()
                    else:
                        slot = self._find_free_slot_locked()
                        if slot is None:
                            evicted = self._evict_oldest_idle_locked()
                            if evicted is not None:
                                slot = evicted.slot
                        if slot is None:
                            raise RuntimeError(
                                f"Maximum screen limit ({self.config.max_screens}) reached"
                            )
                        self._reserved_slots.add(slot)
                        startup_fut = asyncio.get_running_loop().create_future()
                        self._pending_startups[sid] = startup_fut

            if pending_fut is not None:
                await asyncio.shield(pending_fut)
                continue

            if stale is not None:
                self._cancel_viewer(stale)
                try:
                    await asyncio.to_thread(self._destroy_screen_sync, stale)
                finally:
                    async with self._lock:
                        self._reserved_slots.discard(stale.slot)
                continue

            assert slot is not None and startup_fut is not None
            try:
                if evicted is not None:
                    self._cancel_viewer(evicted)
                    await asyncio.to_thread(self._destroy_screen_sync, evicted)

                display_number = self.config.base_display + slot
                vnc_port = self.config.base_vnc_port + slot
                screen = await self.backend.start_screen(
                    slot, sid, display_number, vnc_port
                )
            except BaseException as exc:
                async with self._lock:
                    self._reserved_slots.discard(slot)
                    self._pending_startups.pop(sid, None)
                    if not startup_fut.done():
                        startup_fut.set_exception(exc)
                        startup_fut.exception()
                    self._write_screens_manifest()
                raise

            async with self._lock:
                self._reserved_slots.discard(slot)
                if hold:
                    screen.active_clients = 1
                    screen.disconnected_at = None
                    screen.expires_at = None
                else:
                    now = time.time()
                    screen.active_clients = 0
                    screen.disconnected_at = now
                    screen.expires_at = now + self.config.idle_ttl
                self._screens_by_session[sid] = screen
                self._write_token(screen)
                self._write_screens_manifest()
                self._pending_startups.pop(sid, None)
                if not startup_fut.done():
                    startup_fut.set_result(screen)
                return screen

    async def disconnect_client(
        self, session_id: str, instance_id: str | None = None
    ) -> None:
        async with self._lock:
            screen = self._screens_by_session.get(session_id)
            if screen is None:
                return
            if instance_id is not None and screen.instance_id != instance_id:
                return
            screen.active_clients = max(0, screen.active_clients - 1)
            if screen.active_clients == 0:
                now = time.time()
                screen.disconnected_at = now
                screen.expires_at = now + self.config.idle_ttl
            self._write_screens_manifest()

    async def release(self, session_id: str) -> bool:
        async with self._lock:
            screen = self._screens_by_session.pop(session_id, None)
            if screen is None:
                return False
            self._remove_token(screen)
            self._reserved_slots.add(screen.slot)
            self._write_screens_manifest()
        self._cancel_viewer(screen)
        try:
            await asyncio.to_thread(self._destroy_screen_sync, screen)
        finally:
            async with self._lock:
                self._reserved_slots.discard(screen.slot)
        return True

    async def get(
        self,
        *,
        session_id: str | None = None,
        display: str | None = None,
        touch: bool = False,
    ) -> ScreenInstance | None:
        async with self._lock:
            screen: ScreenInstance | None = None
            if session_id:
                screen = self._screens_by_session.get(session_id)
            elif display:
                for candidate in self._screens_by_session.values():
                    if candidate.display == display:
                        screen = candidate
                        break
            if screen is None or not screen.is_alive():
                return None
            if touch and screen.active_clients == 0:
                screen.expires_at = time.time() + self.config.idle_ttl
                self._write_screens_manifest()
            return screen

    async def launch_chrome(
        self,
        session_id: str,
        *,
        url: str | None = None,
        extra_args: list[str] | None = None,
    ) -> tuple[ScreenInstance, int]:
        screen = await self.get(session_id=session_id, touch=True)
        if screen is None:
            screen = await self.acquire(session_id=session_id, hold=False)
        pid = self.backend.launch_chrome(screen, url=url, extra_args=extra_args)
        return screen, pid

    async def launch_app(
        self,
        session_id: str,
        command: list[str],
        *,
        cwd: str | None = None,
        extra_env: dict[str, str] | None = None,
    ) -> tuple[ScreenInstance, int]:
        screen = await self.get(session_id=session_id, touch=True)
        if screen is None:
            screen = await self.acquire(session_id=session_id, hold=False)
        pid = self.backend.launch_app(screen, command, cwd=cwd, extra_env=extra_env)
        return screen, pid

    async def list_screens(self) -> list[dict[str, Any]]:
        async with self._lock:
            return [
                screen.to_dict(self.config.novnc_base_url)
                for screen in sorted(
                    self._screens_by_session.values(),
                    key=lambda item: item.display_number,
                )
            ]

    async def status(self) -> dict[str, Any]:
        async with self._lock:
            screens = list(self._screens_by_session.values())
            active = sum(1 for s in screens if s.active_clients > 0)
            idle = len(screens) - active
            return {
                "running": True,
                "screens_total": len(screens),
                "screens_active": active,
                "screens_idle": idle,
                "max_screens": self.config.max_screens,
                "idle_ttl_seconds": self.config.idle_ttl,
                "width": self.config.width,
                "height": self.config.height,
                "gpu_available": self.backend.gpu_available,
                "render_node": self.backend.render_node,
                "memory_max": self.config.memory_max,
                "memory_swap_max": self.config.memory_swap_max,
                "socket_path": str(self.config.socket_path),
            }

    async def reap_expired(self) -> list[str]:
        now = time.time()
        to_remove: list[ScreenInstance] = []
        async with self._lock:
            for sid, screen in list(self._screens_by_session.items()):
                dead = not screen.is_alive()
                expired = (
                    screen.active_clients == 0
                    and screen.expires_at is not None
                    and now >= screen.expires_at
                )
                if dead or expired:
                    to_remove.append(self._screens_by_session.pop(sid))
                    self._remove_token(screen)
                    self._reserved_slots.add(screen.slot)
            if to_remove:
                self._write_screens_manifest()
        for screen in to_remove:
            self._cancel_viewer(screen)
            try:
                await asyncio.to_thread(self._destroy_screen_sync, screen)
            finally:
                async with self._lock:
                    self._reserved_slots.discard(screen.slot)
        return [screen.session_id for screen in to_remove]

    async def shutdown_all(self) -> None:
        async with self._lock:
            screens = list(self._screens_by_session.values())
            self._screens_by_session.clear()
            for screen in screens:
                self._remove_token(screen)
            self._write_screens_manifest()
        for screen in screens:
            self._cancel_viewer(screen)
            await asyncio.to_thread(self._destroy_screen_sync, screen)


class DaemonServer:
    """Asyncio NDJSON Unix socket server wrapping ScreenManager."""

    def __init__(self, manager: ScreenManager) -> None:
        self.manager = manager
        self._server: asyncio.AbstractServer | None = None
        self._reaper_task: asyncio.Task[None] | None = None
        self._stop_event = asyncio.Event()
        self._clients: set[asyncio.StreamWriter] = set()

    async def start(self) -> None:
        self.manager.prepare_runtime()
        sock_path = self.manager.config.socket_path
        sock_path.parent.mkdir(parents=True, exist_ok=True)
        sock_path.unlink(missing_ok=True)
        self._server = await asyncio.start_unix_server(
            self._handle_client, path=str(sock_path)
        )
        os.chmod(sock_path, 0o600)
        self._reaper_task = asyncio.create_task(self._reaper_loop())

    async def _reaper_loop(self) -> None:
        interval = max(0.05, self.manager.config.reap_interval)
        while not self._stop_event.is_set():
            try:
                await asyncio.wait_for(self._stop_event.wait(), timeout=interval)
            except asyncio.TimeoutError:
                await self.manager.reap_expired()

    async def _send_json(
        self, writer: asyncio.StreamWriter, payload: dict[str, Any]
    ) -> None:
        writer.write((json.dumps(payload, separators=(",", ":")) + "\n").encode())
        await writer.drain()

    async def _handle_client(
        self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter
    ) -> None:
        held_sessions: list[tuple[str, str]] = []
        self._clients.add(writer)
        try:
            while True:
                raw = await reader.readline()
                if not raw:
                    break
                try:
                    req = json.loads(raw.decode("utf-8"))
                except (UnicodeDecodeError, json.JSONDecodeError) as exc:
                    await self._send_json(
                        writer, {"ok": False, "error": f"invalid JSON: {exc}"}
                    )
                    continue
                if not isinstance(req, dict):
                    await self._send_json(
                        writer, {"ok": False, "error": "request must be a JSON object"}
                    )
                    continue
                resp = await self._dispatch(req, held_sessions)
                await self._send_json(writer, resp)
        except (ConnectionResetError, BrokenPipeError):
            pass
        finally:
            self._clients.discard(writer)
            for sid, inst_id in held_sessions:
                await self.manager.disconnect_client(sid, instance_id=inst_id)
            writer.close()
            try:
                await writer.wait_closed()
            except OSError:
                pass

    async def _dispatch(
        self, req: dict[str, Any], held_sessions: list[tuple[str, str]]
    ) -> dict[str, Any]:
        op = req.get("op")
        try:
            if op == "acquire":
                hold = bool(req.get("hold", True))
                raw_sid = req.get("session_id")
                sid = str(raw_sid) if raw_sid is not None else None
                screen = await self.manager.acquire(session_id=sid, hold=hold)
                if hold:
                    held_sessions.append((screen.session_id, screen.instance_id))
                return {
                    "ok": True,
                    "screen": screen.to_dict(self.manager.config.novnc_base_url),
                }
            if op == "list":
                return {"ok": True, "screens": await self.manager.list_screens()}
            if op == "status":
                return {"ok": True, "status": await self.manager.status()}
            if op == "get":
                screen = await self.manager.get(
                    session_id=req.get("session_id"),
                    display=req.get("display"),
                    touch=bool(req.get("touch", False)),
                )
                if screen is None:
                    return {"ok": False, "error": "screen not found"}
                return {
                    "ok": True,
                    "screen": screen.to_dict(self.manager.config.novnc_base_url),
                }
            if op == "launch_chrome":
                sid = req.get("session_id") or (
                    held_sessions[-1][0] if held_sessions else None
                )
                if not sid:
                    return {"ok": False, "error": "session_id is required"}
                url = req.get("url")
                extra_args = req.get("args")
                if extra_args is not None and not isinstance(extra_args, list):
                    return {"ok": False, "error": "args must be a list of strings"}
                screen, pid = await self.manager.launch_chrome(
                    str(sid),
                    url=str(url) if url else None,
                    extra_args=[str(a) for a in extra_args] if extra_args else None,
                )
                return {
                    "ok": True,
                    "pid": pid,
                    "screen": screen.to_dict(self.manager.config.novnc_base_url),
                }
            if op == "launch":
                sid = req.get("session_id") or (
                    held_sessions[-1][0] if held_sessions else None
                )
                if not sid:
                    return {"ok": False, "error": "session_id is required"}
                command = req.get("command")
                if not isinstance(command, list) or not command:
                    return {
                        "ok": False,
                        "error": "command must be a non-empty list of strings",
                    }
                cwd = req.get("cwd")
                extra_env = req.get("env")
                if extra_env is not None and not isinstance(extra_env, dict):
                    return {"ok": False, "error": "env must be an object"}
                screen, pid = await self.manager.launch_app(
                    str(sid),
                    [str(c) for c in command],
                    cwd=str(cwd) if cwd else None,
                    extra_env=(
                        {str(k): str(v) for k, v in extra_env.items()}
                        if extra_env
                        else None
                    ),
                )
                return {
                    "ok": True,
                    "pid": pid,
                    "screen": screen.to_dict(self.manager.config.novnc_base_url),
                }
            if op == "release":
                sid = req.get("session_id") or (
                    held_sessions[-1][0] if held_sessions else None
                )
                if not sid:
                    return {"ok": False, "error": "session_id is required"}
                sid_str = str(sid)
                released = await self.manager.release(sid_str)
                held_sessions[:] = [
                    entry for entry in held_sessions if entry[0] != sid_str
                ]
                return {"ok": True, "released": released}
            if op == "ping":
                return {"ok": True, "pong": True}
            return {"ok": False, "error": f"unknown op: {op!r}"}
        except Exception as exc:
            return {"ok": False, "error": str(exc)}

    async def stop(self) -> None:
        self._stop_event.set()
        if self._reaper_task is not None:
            self._reaper_task.cancel()
            try:
                await self._reaper_task
            except asyncio.CancelledError:
                pass
        if self._server is not None:
            self._server.close()
            for writer in list(self._clients):
                writer.close()
            await self._server.wait_closed()
        await self.manager.shutdown_all()
        self.manager.config.socket_path.unlink(missing_ok=True)


def request_daemon(
    socket_path: Path, payload: dict[str, Any], timeout: float = 15.0
) -> dict[str, Any]:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(timeout)
        sock.connect(str(socket_path))
        sock.sendall((json.dumps(payload, separators=(",", ":")) + "\n").encode())
        buf = bytearray()
        while True:
            chunk = sock.recv(4096)
            if not chunk:
                break
            buf.extend(chunk)
            if b"\n" in chunk:
                break
    if not buf:
        raise RuntimeError("Empty response from virtual-display daemon")
    line = bytes(buf).split(b"\n", 1)[0]
    return json.loads(line.decode("utf-8"))


def _config_from_args(args: argparse.Namespace) -> DaemonConfig:
    data: dict[str, Any] = {}
    if args.config:
        data = json.loads(Path(args.config).read_text())

    runtime_dir = Path(
        args.runtime_dir or data.get("runtime_dir") or default_runtime_dir()
    )
    socket_path = Path(
        args.socket or data.get("socket_path") or (runtime_dir / "daemon.sock")
    )

    def opt_path(cli_val: str | None, key: str) -> Path | None:
        val = cli_val if cli_val is not None else data.get(key)
        return Path(val) if val else None

    return DaemonConfig(
        runtime_dir=runtime_dir,
        socket_path=socket_path,
        width=int(args.width or data.get("width", DEFAULT_WIDTH)),
        height=int(args.height or data.get("height", DEFAULT_HEIGHT)),
        depth=int(data.get("depth", DEFAULT_DEPTH)),
        base_display=int(data.get("base_display", DEFAULT_BASE_DISPLAY)),
        base_vnc_port=int(data.get("base_vnc_port", DEFAULT_BASE_VNC_PORT)),
        max_screens=int(
            args.max_screens or data.get("max_screens", DEFAULT_MAX_SCREENS)
        ),
        idle_ttl=float(
            args.idle_ttl
            if args.idle_ttl is not None
            else data.get("idle_ttl", DEFAULT_IDLE_TTL)
        ),
        reap_interval=float(data.get("reap_interval", DEFAULT_REAP_INTERVAL)),
        gpu_mode=str(data.get("gpu_mode", "auto")),
        accessibility=bool(data.get("accessibility", True)),
        vnc_password_file=opt_path(None, "vnc_password_file"),
        novnc_dir=opt_path(None, "novnc_dir"),
        portal_html=opt_path(None, "portal_html"),
        novnc_base_url=data.get("novnc_base_url"),
        openbox_config=opt_path(None, "openbox_config"),
        openbox_data_dir=opt_path(None, "openbox_data_dir"),
        tint2_config=opt_path(None, "tint2_config"),
        wallpaper=opt_path(None, "wallpaper"),
        xvnc_bin=str(data.get("xvnc_bin", "Xvnc")),
        openbox_bin=str(data.get("openbox_bin", "openbox")),
        tint2_bin=str(data.get("tint2_bin", "tint2")),
        feh_bin=str(data.get("feh_bin", "feh")),
        dbus_daemon_bin=str(data.get("dbus_daemon_bin", "dbus-daemon")),
        at_spi_bus_launcher_bin=str(
            data.get("at_spi_bus_launcher_bin", "at-spi-bus-launcher")
        ),
        at_spi_registryd_bin=str(data.get("at_spi_registryd_bin", "at-spi2-registryd")),
        chrome_bin=str(data.get("chrome_bin", "chromium")),
        chrome_extra_args=[str(a) for a in data.get("chrome_extra_args", [])],
        openssl_bin=str(data.get("openssl_bin", "openssl")),
        silent_viewer=bool(data.get("silent_viewer", True)),
        memory_max=(
            str(data["memory_max"])
            if "memory_max" in data and data["memory_max"] is not None
            else (None if "memory_max" in data else DEFAULT_MEMORY_MAX)
        ),
        memory_swap_max=(
            str(data["memory_swap_max"])
            if "memory_swap_max" in data and data["memory_swap_max"] is not None
            else (None if "memory_swap_max" in data else DEFAULT_MEMORY_SWAP_MAX)
        ),
        systemd_run_bin=str(data.get("systemd_run_bin", "systemd-run")),
        systemctl_bin=str(data.get("systemctl_bin", "systemctl")),
        env_bin=str(data.get("env_bin", "env")),
    )


async def _run_serve(config: DaemonConfig) -> int:
    backend = XvncScreenBackend(config)
    manager = ScreenManager(config, backend)
    server = DaemonServer(manager)
    await server.start()

    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, stop_event.set)
        except NotImplementedError:
            pass

    try:
        await stop_event.wait()
    finally:
        await server.stop()
    return 0


def _resolve_session_id(explicit: str | None) -> str | None:
    if explicit:
        return explicit
    return os.environ.get("VIRTUAL_DISPLAY_SESSION") or None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="virtual-display",
        description="Manage per-session virtual X11 displays for AI agents.",
    )
    parser.add_argument(
        "--socket",
        help="Daemon Unix socket path (default: $VIRTUAL_DISPLAY_SOCKET or $XDG_RUNTIME_DIR/virtual-display/daemon.sock)",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    serve_p = sub.add_parser("serve", help="Run the virtual-display daemon")
    serve_p.add_argument("--config", help="JSON configuration file path")
    serve_p.add_argument("--runtime-dir", help="Override runtime directory")
    serve_p.add_argument("--width", type=int, help="Screen width")
    serve_p.add_argument("--height", type=int, help="Screen height")
    serve_p.add_argument("--max-screens", type=int, help="Maximum concurrent screens")
    serve_p.add_argument("--idle-ttl", type=float, help="Idle TTL in seconds")

    sub.add_parser("status", help="Show daemon status")
    sub.add_parser("list", help="List active and idle screens")

    acq_p = sub.add_parser("acquire", help="Acquire or reattach a private screen")
    acq_p.add_argument("--session", help="Session ID (auto-generated if omitted)")

    rel_p = sub.add_parser("release", help="Immediately destroy a screen")
    rel_p.add_argument("session", help="Session ID to destroy")

    chrome_p = sub.add_parser(
        "chrome", help="Launch Chrome/Chromium on a screen with an isolated profile"
    )
    chrome_p.add_argument("--session", help="Session ID")
    chrome_p.add_argument("url", nargs="?", help="Optional URL to open")
    chrome_p.add_argument(
        "extra_args", nargs=argparse.REMAINDER, help="Extra Chrome arguments"
    )

    run_p = sub.add_parser(
        "run", help="Run a command inside a private screen's environment"
    )
    run_p.add_argument("--session", help="Session ID")
    run_p.add_argument(
        "cmd", nargs=argparse.REMAINDER, help="Command to execute (prefix with --)"
    )

    args = parser.parse_args(argv)

    if args.command == "serve":
        config = _config_from_args(args)
        return asyncio.run(_run_serve(config))

    sock_path = Path(args.socket) if args.socket else default_socket_path()

    if args.command == "status":
        resp = request_daemon(sock_path, {"op": "status"})
        print(json.dumps(resp, indent=2))
        return 0 if resp.get("ok") else 1

    if args.command == "list":
        resp = request_daemon(sock_path, {"op": "list"})
        print(json.dumps(resp, indent=2))
        return 0 if resp.get("ok") else 1

    if args.command == "acquire":
        resp = request_daemon(
            sock_path,
            {
                "op": "acquire",
                "session_id": _resolve_session_id(args.session),
                "hold": False,
            },
        )
        print(json.dumps(resp, indent=2))
        return 0 if resp.get("ok") else 1

    if args.command == "release":
        resp = request_daemon(sock_path, {"op": "release", "session_id": args.session})
        print(json.dumps(resp, indent=2))
        return 0 if resp.get("ok") else 1

    if args.command == "chrome":
        extra = [a for a in (args.extra_args or []) if a != "--"]
        sid = _resolve_session_id(args.session)
        if not sid:
            acq = request_daemon(sock_path, {"op": "acquire", "hold": False})
            if not acq.get("ok"):
                print(json.dumps(acq, indent=2), file=sys.stderr)
                return 1
            sid = acq["screen"]["session_id"]
        resp = request_daemon(
            sock_path,
            {
                "op": "launch_chrome",
                "session_id": sid,
                "url": args.url,
                "args": extra,
            },
        )
        print(json.dumps(resp, indent=2))
        return 0 if resp.get("ok") else 1

    if args.command == "run":
        cmd = list(args.cmd or [])
        if cmd and cmd[0] == "--":
            cmd = cmd[1:]
        if not cmd:
            parser.error("run requires a command after --")
        sid = _resolve_session_id(args.session)
        if not sid:
            acq = request_daemon(sock_path, {"op": "acquire", "hold": False})
            if not acq.get("ok"):
                print(json.dumps(acq, indent=2), file=sys.stderr)
                return 1
            sid = acq["screen"]["session_id"]
        else:
            acq = request_daemon(
                sock_path, {"op": "acquire", "session_id": sid, "hold": False}
            )
            if not acq.get("ok"):
                print(json.dumps(acq, indent=2), file=sys.stderr)
                return 1
        env = os.environ.copy()
        env.update(acq["screen"]["env"])
        return subprocess.call(cmd, env=env)

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
