"""Several windows of one app, on a private Xvfb. Run after zig build examples."""
import os
import subprocess as sp
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DISPLAY = os.environ.get("ZER0_X11_DISPLAY", ":96")
ENV = dict(os.environ, DISPLAY=DISPLAY, DBUS_SESSION_BUS_ADDRESS="unix:path=/nonexistent/zer0-no-bus")
ICD = Path("/usr/share/vulkan/icd.d/lvp_icd.x86_64.json")
if ICD.exists():
    ENV["VK_ICD_FILENAMES"] = str(ICD)
ENV.pop("WAYLAND_DISPLAY", None)
fails = 0


def xdo(*args, check=True):
    return sp.run(["xdotool", *map(str, args)], env=ENV, text=True, capture_output=True, timeout=8, check=check).stdout.strip()


def find(name):
    return xdo("search", "--onlyvisible", "--name", name, check=False).split()


def until(what, test, seconds=8):
    global fails
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if test():
            print("PASS", what)
            return True
        time.sleep(.05)
    names = [xdo("getwindowname", w, check=False) for w in find(".")]
    print("FAIL", what, "- windows:", [n for n in names if n])
    fails += 1
    return False


def press(window, *keys):
    xdo("windowfocus", "--sync", window)
    time.sleep(.15)
    for key in keys:
        xdo("key", key)
        time.sleep(.1)


def ask_close(window):
    sp.run([CLIENT, "close", window], env=ENV, check=True, timeout=8, stdout=sp.DEVNULL)


CLIENT = "/tmp/zer0-windows-client-%d" % os.getpid()
sp.run(["gcc", "-O1", "-o", CLIENT, ROOT / "scripts/verify_os_x11_client.c", "-lX11", "-lXfixes"], check=True)
server = sp.Popen(["Xvfb", DISPLAY, "-screen", "0", "1280x800x24", "-nolisten", "tcp"], stderr=sp.DEVNULL)
app = None
try:
    time.sleep(.7)
    app = sp.Popen([ROOT / "zig-out/bin/zer0-windows"], env=ENV)
    until("the main window opens", lambda: find("^zer0 windows$"))
    main = find("^zer0 windows$")[0]
    time.sleep(.5)
    press(main, "Tab", "Return")
    until("a window opens from inside the app", lambda: find("^Document 1$"))
    press(main, "Return")
    until("and a second one", lambda: find("^Document 2$"))
    one, two = find("^Document 1$")[0], find("^Document 2$")[0]
    owner = sp.run(["xprop", "-id", one, "WM_TRANSIENT_FOR"], env=ENV, text=True, capture_output=True).stdout
    until("document windows belong to the main window", lambda: int(owner.split()[-1], 16) == int(main), 1)
    time.sleep(.4)
    press(two, "Tab", "Return")
    until("input reaches only its own window", lambda: find("^.Document 2$") and find("^Document 1$"))
    ask_close(two)
    until("onCloseRequested keeps a window open", lambda: find("save first"))
    press(two, "Tab", "Return")
    until("saving clears the mark", lambda: find("^Document 2$"))
    ask_close(two)
    until("then it closes, the others stay", lambda: not find("Document 2") and find("^Document 1$") and find("^zer0 windows$"))
    press(main, "Tab", "Return")
    until("quit closes every window and ends the app", lambda: app.poll() == 0)
finally:
    if app and app.poll() is None:
        app.kill()
    server.kill()
    os.unlink(CLIENT)
sys.exit(fails > 0)
