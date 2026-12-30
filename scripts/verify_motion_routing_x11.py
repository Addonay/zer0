#!/usr/bin/env python3
"""External X11 + Xvfb + xdotool verification for displayed-geometry motion routing.

Launches `zig-out/bin/zer0-motion-probe --trace --dy <dy>` (authored strictly
through the public MotionRequest API, zero private action map / slot access),
finds the visible translated `+` button by blue pixel centroid, clicks the
VISIBLE translated position and the VACATED original layout position, and
reports exact `actions` counts and screenshot paths.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

BIN = os.path.abspath("zig-out/bin/zer0-motion-probe")
LVP_ICD = next((p for p in ("/usr/share/vulkan/icd.d/lvp_icd.x86_64.json", "/usr/share/vulkan/icd.d/lvp_icd.json") if os.path.exists(p)), "/usr/share/vulkan/icd.d/lvp_icd.json")


def run(cmd, env=None, check=True):
    return subprocess.run(cmd, env=env, check=check, capture_output=True, text=True)


def wait_for_window(env, timeout=8.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        for args in (
            ["xdotool", "search", "--onlyvisible", "--name", "Motion Probe"],
            ["xdotool", "search", "--onlyvisible", "--class", "zer0"],
            ["xdotool", "search", "--onlyvisible", "."],
        ):
            res = run(args, env=env, check=False)
            for wid in [line.strip() for line in res.stdout.splitlines() if line.strip()]:
                geom = run(["xdotool", "getwindowgeometry", wid], env=env, check=False).stdout
                if "1024x768" not in geom and "Geometry:" in geom:
                    return wid
        time.sleep(0.1)
    raise RuntimeError("Window never appeared")


def capture_ppm(env, wid, path):
    run(["import", "-window", wid, "-depth", "8", path], env=env)
    with open(path, "rb") as f:
        data = f.read()
    i = 0
    tokens = []
    while len(tokens) < 4:
        while data[i:i+1] in (b" ", b"\t", b"\r", b"\n"):
            i += 1
        if data[i:i+1] == b"#":
            while data[i:i+1] not in (b"\n", b""):
                i += 1
            continue
        j = i
        while data[j:j+1] not in (b" ", b"\t", b"\r", b"\n", b""):
            j += 1
        tokens.append(data[i:j])
        i = j
    w, h = int(tokens[1]), int(tokens[2])
    rgb = data[i + 1 :]
    return w, h, rgb


def blue_button_center(rgb, w, h):
    sx = sy = n = 0
    for y in range(h):
        row = y * w * 3
        for x in range(w):
            r, g, b = rgb[row + x * 3], rgb[row + x * 3 + 1], rgb[row + x * 3 + 2]
            if b > 150 and b > r + 80:
                sx += x
                sy += y
                n += 1
    assert n > 200, f"Could not find translated blue '+' button (found {n} blue px)"
    return round(sx / n), round(sy / n), n


def last_trace(text):
    m = re.findall(
        r"TRACE builders=(\d+) commits=(\d+) layouts=(\d+) reshapes=(\d+) "
        r"draws=(\d+) uploads=(\d+) frames=(\d+) actions=(\d+) idle_waits=(\d+)",
        text,
    )
    if not m:
        return None
    keys = ["builders", "commits", "layouts", "reshapes", "draws", "uploads", "frames", "actions", "idle_waits"]
    return {k: int(v) for k, v in zip(keys, m[-1])}


def read_log(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


def wait_first_frame(log_path, timeout=30.0):
    """The window maps before Vulkan is ready, and software Vulkan is slow to start."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        if "zer0 x11 / Vulkan /" in read_log(log_path):
            time.sleep(0.6)
            return
        time.sleep(0.05)


def probe_case(dy, allow_failure=False):
    display = ":99"
    for cand in range(99, 130):
        if not os.path.exists(f"/tmp/.X{cand}-lock"):
            display = f":{cand}"
            break
    tmpdir = tempfile.mkdtemp(prefix=f"zer0-motion-dy{int(dy)}-")
    log_path = os.path.join(tmpdir, "probe.log")
    xvfb = subprocess.Popen(
        ["Xvfb", display, "-screen", "0", "1024x768x24", "-nolisten", "tcp"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    app = None
    log_file = open(log_path, "w", encoding="utf-8")
    try:
        time.sleep(0.4)
        env = os.environ.copy()
        env.pop("WAYLAND_DISPLAY", None)
        env["DISPLAY"] = display
        env["XDG_SESSION_TYPE"] = "x11"
        env["VK_ICD_FILENAMES"] = LVP_ICD
        app = subprocess.Popen([BIN, "--trace", "--dy", str(dy)], env=env, stdout=log_file, stderr=subprocess.STDOUT)
        wid = wait_for_window(env)
        wait_first_frame(log_path)
        run(["xdotool", "windowmove", wid, "100", "100"], env=env)
        run(["xdotool", "windowfocus", "--sync", wid], env=env)
        time.sleep(0.45)

        ppm = os.path.join(tmpdir, "probe.ppm")
        png = os.path.join(tmpdir, "probe.png")
        w, h, rgb = capture_ppm(env, wid, ppm)
        run(["convert", ppm, png], env=env, check=False)
        vis_x, vis_y, blue_px = blue_button_center(rgb, w, h)
        old_x, old_y = vis_x, round(vis_y - dy)

        def click(rx, ry):
            run(["xdotool", "mousemove", "--window", wid, str(rx), str(ry)], env=env)
            time.sleep(0.05)
            run(["xdotool", "mousedown", "1"], env=env)
            time.sleep(0.05)
            run(["xdotool", "mouseup", "1"], env=env)
            time.sleep(0.25)

        # Click visible translated button first.
        click(vis_x, vis_y)
        t_vis = last_trace(read_log(log_path))
        # Then click vacated original layout position.
        click(old_x, old_y)
        t_old = last_trace(read_log(log_path))

        print(
            f"dy={dy:+.0f}: visible=({vis_x},{vis_y}) blue_px={blue_px} -> actions={t_vis['actions']}; "
            f"vacated=({old_x},{old_y}) -> actions_total={t_old['actions']} (+{t_old['actions'] - t_vis['actions']}); "
            f"shot={png}"
        )
        if not allow_failure:
            assert t_vis["actions"] == 1, f"Expected visible click ({vis_x},{vis_y}) to fire once, got {t_vis}"
            assert t_old["actions"] == 1, f"Expected vacated click ({old_x},{old_y}) to miss, got {t_old}"
        return t_vis["actions"], t_old["actions"] - t_vis["actions"], png
    finally:
        if app is not None:
            app.terminate()
            try:
                app.wait(timeout=3)
            except subprocess.TimeoutExpired:
                app.kill()
        log_file.close()
        xvfb.terminate()
        xvfb.wait(timeout=3)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--report-only", action="store_true")
    args = parser.parse_args()
    if not os.path.exists(BIN):
        raise SystemExit(f"Missing {BIN}; run `zig build` first.")
    for dy in (-54.0, 60.0):
        probe_case(dy, allow_failure=args.report_only)
    if not args.report_only:
        print("PASS [motion_routing_displayed_geometry]")


if __name__ == "__main__":
    main()
