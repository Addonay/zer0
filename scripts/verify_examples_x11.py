"""Run after zig build examples. All input goes to a private nested X server."""
import os
import subprocess as sp
import sys
import tempfile
import time
from pathlib import Path
from PIL import Image, ImageChops, ImageStat

ROOT = Path(__file__).resolve().parents[1]
NAMES = ("editor", "titlebar", "node-editor", "liquid-glass", "animations", "transitions")


def xdo(*args):
    return sp.check_output(["xdotool", *map(str, args)], text=True, timeout=8).strip()


def snap(window, path):
    time.sleep(.3)
    sp.run(["import", "-window", window, path], check=True, timeout=8)
    image = Image.open(path).convert("RGB")
    assert max(ImageStat.Stat(image).stddev) > 5, f"Blank image: {path}"
    return image


def await_text(note, expected):
    deadline = time.monotonic() + 6
    while time.monotonic() < deadline:
        if note.exists() and note.read_text() == expected:
            return
        time.sleep(.05)
    actual = note.read_text() if note.exists() else None
    raise AssertionError(f"Expected {expected!r}, got {actual!r}")


def exercise(name, folder, client):
    exe = ROOT / "zig-out/bin" / ("zer0-" + name)
    proc = sp.Popen([exe], cwd=folder)
    try:
        wid = xdo("search", "--sync", "--onlyvisible", "--class", "^zer0(-[a-z-]+)?$").splitlines()[-1]
        xdo("windowfocus", "--sync", wid)

        def move(x, y):
            xdo("mousemove", "--window", wid, x, y)
            time.sleep(.12)

        def drag(x, y, dx, dy):
            move(x, y)
            xdo("mousedown", 1)
            time.sleep(.15)
            xdo("mousemove_relative", dx, dy)
            time.sleep(.15)
            xdo("mouseup", 1)

        time.sleep(.6)
        xdo("windowactivate", "--sync", wid)
        move(20, 60)
        before = snap(wid, folder / f"{name}.png")
        if name == "editor":
            xdo("key", "ctrl+a")
            xdo("type", "--delay", 35, "First line")
            xdo("key", "Return")
            xdo("type", "--delay", 35, "Second")
            xdo("key", "ctrl+s")
            time.sleep(.25)
            note = folder / "zer0-note.txt"
            await_text(note, "First line\nSecond")
            xdo("key", "BackSpace", "ctrl+z", "End", "Return")
            xdo("type", "Third")
            xdo("key", "ctrl+s")
            time.sleep(.25)
            await_text(note, "First line\nSecond\nThird")
        elif name == "titlebar":
            initial = xdo("getwindowgeometry", wid)
            drag(265, 24, 80, 50)
            assert xdo("getwindowgeometry", wid) != initial, "Titlebar did not move window"
            move(140, 20)
            xdo("click", 1)
            move(20, 60)
        elif name == "node-editor":
            # Source output to the second input on the display node.
            move(280, 356)
            xdo("click", 1)
            move(680, 386)
            xdo("click", 1)
            move(20, 60)
            wired = snap(wid, folder / "node-wired.png")
            assert ImageChops.difference(before, wired).crop((310, 337, 630, 400)).getbbox()
            drag(447, 219, 12, 107)
            xdo("key", "n")
            added = snap(wid, folder / "node-added.png")
            xdo("key", "Delete")
            assert ImageChops.difference(added, snap(wid, folder / "node-removed.png")).getbbox()
        else:
            x, y = (140, 304) if name == "liquid-glass" else (304, 223)
            move(x, y)
            time.sleep(1.2)
            before = snap(wid, folder / f"{name}-pointer.png")
            xdo("click", 1)
            time.sleep(1.2)
        after = snap(wid, folder / f"{name}-after.png")
        assert ImageChops.difference(before, after).getbbox(), f"No response from {name}"
        if name == "titlebar":
            move(715, 20)
            xdo("click", 1)
        else:
            sp.run([client, "close", wid], check=True, timeout=8, stdout=sp.DEVNULL)
        assert proc.wait(timeout=5) == 0
        print(f"PASS {name}", flush=True)
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()


def main():
    folder = Path(tempfile.mkdtemp(prefix="zer0-gallery-"))
    print(f"Captures in {folder}", flush=True)
    client = folder / "client"
    sp.run(["gcc", "-O1", "-o", client, ROOT / "scripts/verify_os_x11_client.c", "-lX11", "-lXfixes", "-lXext"], check=True)
    wm = sp.Popen(["openbox"], stdout=sp.DEVNULL, stderr=sp.DEVNULL)
    try:
        time.sleep(.5)
        for name in NAMES:
            exercise(name, folder, client)
    finally:
        wm.terminate()
        wm.wait(timeout=5)


if __name__ == "__main__":
    if os.environ.get("ZER0_XVFB_CHILD") != "1":
        env = dict(os.environ, XDG_SESSION_TYPE="x11", ZER0_XVFB_CHILD="1")
        env.pop("WAYLAND_DISPLAY", None)
        lvp = next((p for p in (Path("/usr/share/vulkan/icd.d/lvp_icd.x86_64.json"), Path("/usr/share/vulkan/icd.d/lvp_icd.json")) if p.exists()), Path("/usr/share/vulkan/icd.d/lvp_icd.json"))
        if lvp.exists():
            env["VK_DRIVER_FILES"] = str(lvp)
        os.execvpe("xvfb-run", ["xvfb-run", "-a", "-s", "-screen 0 1400x960x24",
                                sys.executable, str(Path(__file__).resolve())], env)
    main()
