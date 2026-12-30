"""Open every small example on private X servers and check that it draws.

Run after `zig build examples`, with a Vulkan driver (lavapipe will do):

    python3 scripts/verify_small_examples.py [--out FOLDER] [NAME...]

Pictures of them go to FOLDER when it is given. An example passes when its
windows show something, it is still running after that, and it wrote no error.
"""
import argparse
import os
import subprocess as sp
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from PIL import Image, ImageStat

import xvfb

ROOT = Path(__file__).resolve().parents[1]
EXE = ROOT / "zig-out/bin/zer0-small"
# How many windows open at the start, where it is not one.
WINDOWS = {"window-position": 5, "window-moving": 3, "quit-on-close": 2, "shared-state": 2}


def windows(name, env):
    found = sp.run(["xdotool", "search", "--onlyvisible", "--class", f"^zer0-{name}$"], env=env, capture_output=True, text=True)
    return found.stdout.split()


def picture(window, path, env):
    """Save what the window shows. Returns whether it shows anything."""
    sp.run(["import", "-window", window, path], env=env, check=True, timeout=15)
    return max(ImageStat.Stat(Image.open(path).convert("RGB")).stddev) > 3


def check(name, folder):
    server, display = xvfb.start("1280x900x24")
    log = (folder / f"{name}.log").open("w+")
    app = wm = None
    try:
        env = {k: v for k, v in os.environ.items() if k not in ("WAYLAND_DISPLAY", "SWAYSOCK", "DBUS_SESSION_BUS_ADDRESS")}
        env["DISPLAY"] = display
        wm = sp.Popen(["openbox"], env=env, stdout=sp.DEVNULL, stderr=sp.DEVNULL)
        # While it starts, openbox can lose a window that asks to be shown.
        ready = time.monotonic() + 10
        while "window id" not in sp.run(["xprop", "-root", "_NET_SUPPORTING_WM_CHECK"], env=env, capture_output=True, text=True).stdout:
            assert time.monotonic() < ready, "openbox did not start"
            time.sleep(.02)
        app = sp.Popen([EXE, name], env=env, cwd=folder, stdin=sp.PIPE, stdout=log, stderr=log, text=True)
        if name == "window-on-demand":
            app.stdin.write("add Buy milk\nadd Water the plants\nshow\n")
            app.stdin.flush()
        wanted = WINDOWS.get(name, 1)
        deadline = time.monotonic() + 15
        while len(windows(name, env)) < wanted:
            assert app.poll() is None, f"ended with {app.returncode}"
            assert time.monotonic() < deadline, f"{len(windows(name, env))} of {wanted} windows"
            time.sleep(.1)
        # The first frame takes seconds on a slow machine.
        deadline = time.monotonic() + 20
        for i, window in enumerate(windows(name, env)):
            while not picture(window, folder / f"{name}-{i}.png", env):
                assert time.monotonic() < deadline, f"window {i} is blank"
                time.sleep(.1)
        # Pictures decode and entrances finish.
        time.sleep(1.2)
        for i, window in enumerate(windows(name, env)):
            assert picture(window, folder / f"{name}-{i}.png", env), f"window {i} went blank"
        if wanted > 1:
            sp.run(["import", "-window", "root", folder / f"{name}-all.png"], env=env, check=True, timeout=15)
        assert app.poll() is None, f"ended with {app.returncode}"
        log.seek(0)
        bad = [l for l in log if any(w in l for w in ("error", "warning", "panic", "failed"))]
        assert not bad, bad[0].strip()
        return None
    except Exception as e:
        return f"{name}: {e}"
    finally:
        for p in (app, wm, server):
            if p and p.poll() is None:
                p.terminate()
        for p in (app, wm, server):
            if p:
                try:
                    p.wait(5)
                except sp.TimeoutExpired:
                    p.kill()
        log.close()


def main():
    args = argparse.ArgumentParser()
    args.add_argument("--out", type=Path)
    args.add_argument("names", nargs="*")
    opts = args.parse_args()
    listed = sp.run([EXE, "--list"], capture_output=True, text=True, check=True).stderr.split()
    names = opts.names or listed
    with tempfile.TemporaryDirectory() as temp:
        folder = opts.out or Path(temp)
        folder.mkdir(parents=True, exist_ok=True)
        with ThreadPoolExecutor(max(2, min(4, (os.cpu_count() or 2) // 2))) as pool:
            failures = [f for f in pool.map(lambda n: check(n, folder.resolve()), names) if f]
    for f in failures:
        print("FAIL", f)
    print(f"{len(names) - len(failures)} of {len(names)} small examples drew their windows")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
