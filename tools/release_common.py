#!/usr/bin/env python3
"""Shared process-isolation helpers for renderer-sensitive release work."""

from __future__ import annotations

import ctypes
import subprocess
import sys
from pathlib import Path
from typing import Iterable


def process_executable(pid: int) -> Path | None:
    """Return the kernel-reported executable path for *pid* when available."""
    if sys.platform == "darwin":
        try:
            libproc = ctypes.CDLL("/usr/lib/libproc.dylib")
            proc_pidpath = libproc.proc_pidpath
            proc_pidpath.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32]
            proc_pidpath.restype = ctypes.c_int
            buffer = ctypes.create_string_buffer(4096)
            length = proc_pidpath(pid, buffer, len(buffer))
            if length > 0:
                return Path(buffer.value.decode("utf-8", errors="surrogateescape"))
        except (OSError, ValueError):
            pass
    result = subprocess.run(
        ["/bin/ps", "-p", str(pid), "-o", "comm="],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    value = result.stdout.strip()
    return Path(value) if value else None


def _is_exported_godot_app(executable: Path) -> bool:
    value = executable.as_posix()
    marker = ".app/Contents/MacOS/"
    lowered = value.casefold()
    index = lowered.find(marker.casefold())
    if index < 0:
        return False
    app = Path(value[: index + len(".app")])
    resources = app / "Contents" / "Resources"
    try:
        return resources.is_dir() and any(resources.glob("*.pck"))
    except OSError:
        return False


def active_renderer_or_writer_processes(ignore_pids: Iterable[int] = ()) -> list[str]:
    """Find Godot, Blender, and exported Godot-app processes by real executable.

    Looking at the kernel executable path avoids the old blind spots for Homebrew
    ``godot`` binaries and renamed exported games outside a particular build path.
    Exported Godot apps are identified by their sibling ``Resources/*.pck``.
    """
    ignored = {int(pid) for pid in ignore_pids}
    result = subprocess.run(
        ["/bin/ps", "-axo", "pid=,args="],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    active: list[str] = []
    for line in result.stdout.splitlines():
        stripped = line.strip()
        if not stripped:
            continue
        pid_text, separator, args = stripped.partition(" ")
        if not separator:
            continue
        try:
            pid = int(pid_text)
        except ValueError:
            continue
        if pid in ignored:
            continue
        executable = process_executable(pid)
        if executable is None:
            # libproc can transiently refuse a path while the GPU process is
            # saturated. Never turn that read failure into a false "clear" lock:
            # Godot/Blender command names are still visible in ps, and an exported
            # app root can be recovered up to the stable .app boundary even when
            # its executable name or parent folders contain spaces.
            first_argument = args.strip().split(None, 1)[0].casefold() if args.strip() else ""
            fallback_name = Path(first_argument).name
            app_marker = ".app/Contents/MacOS/"
            app_index = args.casefold().find(app_marker.casefold())
            exported_app = None
            if app_index >= 0:
                exported_app = Path(args[: app_index + len(".app")])
            is_fallback_renderer = (
                fallback_name == "godot" or fallback_name.startswith("godot-") or
                fallback_name.startswith("godot4") or fallback_name == "blender" or
                fallback_name.startswith("blender-")
            )
            if is_fallback_renderer or (exported_app is not None and _is_exported_godot_app(exported_app / "Contents" / "MacOS" / "unknown")):
                active.append(f"pid={pid} executable=<ps-fallback> args={args.strip()}")
            continue
        name = executable.name.casefold()
        is_godot = name == "godot" or name.startswith("godot-") or name.startswith("godot4")
        is_blender = name == "blender" or name.startswith("blender-")
        if is_godot or is_blender or _is_exported_godot_app(executable):
            active.append(f"pid={pid} executable={executable} args={args.strip()}")
    return active


def assert_renderer_exclusive(ignore_pids: Iterable[int] = ()) -> None:
    active = active_renderer_or_writer_processes(ignore_pids)
    if active:
        raise RuntimeError("another renderer or asset writer is active:\n" + "\n".join(active))
