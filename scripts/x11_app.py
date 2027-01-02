"""One example app on a private X server, driven by xdotool and read by eye."""
import os
import re
import subprocess as sp
import tempfile
import time
from pathlib import Path
from PIL import Image, ImageChops

import xvfb

ROOT = Path(__file__).resolve().parents[1]
DRIVERS = ("/usr/share/vulkan/icd.d/lvp_icd.x86_64.json", "/usr/share/vulkan/icd.d/lvp_icd.json")


class App:
    """`with App("counter", "Counter") as app:` starts it and ends it."""

    def __init__(self, name, title, *args):
        self.name, self.title, self.args = name, title, args
        self.folder = Path(tempfile.mkdtemp(prefix=f"zer0-{name}-x11-"))
        self.shots = 0

    def __enter__(self):
        self.server, display = xvfb.start()
        self.env = dict(os.environ, DISPLAY=display, XDG_SESSION_TYPE="x11", ZER0_TRACE="1")
        self.env.pop("WAYLAND_DISPLAY", None)
        driver = next((d for d in DRIVERS if os.path.exists(d)), None)
        if driver:
            self.env["VK_DRIVER_FILES"] = driver
        self.log = open(self.folder / "log.txt", "w+")
        exe = ROOT / f"zig-out/bin/zer0-{self.name}"
        self.process = sp.Popen([exe, *self.args], env=self.env, stdout=self.log, stderr=sp.STDOUT)
        try:
            self._ready()
        except BaseException:
            self.__exit__()
            raise
        return self

    def __exit__(self, *_):
        if self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=3)
            except sp.TimeoutExpired:
                self.process.kill()
        self.log.close()
        self.server.terminate()
        self.server.wait(timeout=3)
        print("pictures in", self.folder)

    def _ready(self):
        """The window is there before Vulkan is, and software Vulkan starts slowly."""
        deadline = time.monotonic() + 30
        self.window = None
        while "zer0 x11 / Vulkan /" not in self.text() or not self.window:
            assert self.process.poll() is None, "the app ended:\n" + self.text()
            assert time.monotonic() < deadline, "no window:\n" + self.text()
            found = self.xdo("search", "--onlyvisible", "--name", f"^{self.title}$", check=False)
            self.window = found.split()[0] if found else None
            time.sleep(.05)
        self.xdo("windowmove", self.window, 100, 100)
        self.xdo("mousemove", 10, 10)
        self.xdo("windowfocus", "--sync", self.window)
        self.settle()

    def xdo(self, *args, check=True):
        args = ["xdotool", *map(str, args)]
        return sp.run(args, env=self.env, check=check, text=True, capture_output=True, timeout=10).stdout.strip()

    def text(self):
        return (self.folder / "log.txt").read_text(errors="replace")

    def count(self, name):
        """The last value of a counter in the trace, such as `actions`."""
        found = re.findall(rf"^TRACE .*\b{name}=(\d+)", self.text(), re.M)
        return int(found[-1]) if found else 0

    def settle(self, timeout=8):
        """Wait until nothing is drawn any more. False when it never ends."""
        deadline = time.monotonic() + timeout
        time.sleep(.15)
        while time.monotonic() < deadline:
            before = self.count("frames")
            time.sleep(.25)
            if self.count("frames") == before:
                return True
        return False

    def keys(self, *keys):
        for key in keys:
            self.xdo("key", key)
            time.sleep(.04)
        self.settle()

    def type(self, text):
        self.xdo("type", "--delay", 30, text)
        self.settle()

    def move(self, x, y):
        self.xdo("mousemove", "--window", self.window, x, y)
        time.sleep(.06)

    def down(self):
        self.xdo("mousedown", 1)
        time.sleep(.06)

    def up(self):
        self.xdo("mouseup", 1)
        self.settle()

    def click(self, x, y):
        self.move(x, y)
        self.down()
        self.up()

    def wheel(self, x, y, times):
        self.move(x, y)
        self.xdo("click", "--repeat", times, "--delay", 30, 5)
        self.settle()

    def picture(self, box=None):
        """What the window shows, or a part of it: (left, top, right, bottom)."""
        path = self.folder / f"{self.shots:02}.png"
        self.shots += 1
        sp.run(["import", "-window", self.window, path], env=self.env, check=True, timeout=15)
        image = Image.open(path).convert("RGB")
        return image.crop(box) if box else image


def differ(a, b):
    return a.size != b.size or ImageChops.difference(a, b).getbbox() is not None


def where(image, test, least=40):
    """The box around all pixels that pass `test`, or None for too few."""
    width, _ = image.size
    hits = [i for i, p in enumerate(image.getdata()) if test(*p)]
    if len(hits) < least:
        return None
    xs, ys = [i % width for i in hits], [i // width for i in hits]
    return min(xs), min(ys), max(xs) + 1, max(ys) + 1


def primary(r, g, b):
    """The blue of the theme: focus rings and main buttons."""
    return b > 200 and r < 150 and g < 150


def dark(r, g, b):
    return max(r, g, b) < 110


def ok(what, good, detail=""):
    print("PASS" if good else "FAIL", what, "" if good else detail, flush=True)
    if not good:
        raise SystemExit(1)
