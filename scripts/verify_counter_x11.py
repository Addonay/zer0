#!/usr/bin/env python3
"""External X11 + Xvfb + xdotool verification for `zer0-counter`.

Drives the actual native `zig-out/bin/zer0-counter` executable externally,
checks backend selection, captures client framebuffer pixels via ImageMagick
`import`, compares the **numeric glyph region** (not only whole-window hashes),
checks 0->1->2, disabled Reset, keyboard Space/Enter, drag-out cancel,
Shift+Tab decrement, 9->10 reflow width expansion, resize, Reset->0 parity,
and quiescence after settling.

Usage:
    python3 scripts/verify_counter_x11.py
"""
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time

BIN = os.path.abspath("zig-out/bin/zer0-counter")
LVP_ICD = next((p for p in ("/usr/share/vulkan/icd.d/lvp_icd.x86_64.json", "/usr/share/vulkan/icd.d/lvp_icd.json") if os.path.exists(p)), "/usr/share/vulkan/icd.d/lvp_icd.json")


def run(cmd, env=None, check=True):
    return subprocess.run(cmd, env=env, check=check, capture_output=True, text=True)


def wait_for_window(env, pid, timeout=8.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        for args in (
            ["xdotool", "search", "--onlyvisible", "--name", "Counter"],
            ["xdotool", "search", "--onlyvisible", "--class", "zer0"],
            ["xdotool", "search", "--onlyvisible", "."],
        ):
            res = run(args, env=env, check=False)
            ids = [line.strip() for line in res.stdout.splitlines() if line.strip()]
            for wid in ids:
                geom = run(["xdotool", "getwindowgeometry", wid], env=env, check=False).stdout
                if "1024x768" not in geom and "Geometry:" in geom:
                    return wid
        time.sleep(0.1)
    raise RuntimeError(f"Window for pid={pid} never appeared")


def capture_ppm(env, wid, path):
    # Capture exact 8-bit RGB client window using ImageMagick `import -window <wid>`.
    run(["import", "-window", wid, "-depth", "8", path], env=env)
    with open(path, "rb") as f:
        data = f.read()
    # Parse binary PPM (P6), tolerating optional comment lines.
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
    assert tokens[0] == b"P6", f"Expected P6 PPM, got {tokens[0]!r}"
    w, h, maxval = int(tokens[1]), int(tokens[2]), int(tokens[3])
    assert maxval == 255, f"Expected maxval 255, got {maxval}"
    rgb = data[i + 1 :]
    assert len(rgb) == w * h * 3, f"Expected {w*h*3} bytes, got {len(rgb)} for {w}x{h}"
    return w, h, rgb


def crop_bytes(rgb, w, h, x0, y0, x1, y1):
    x0 = max(0, min(w, x0))
    x1 = max(0, min(w, x1))
    y0 = max(0, min(h, y0))
    y1 = max(0, min(h, y1))
    out = bytearray()
    for y in range(y0, y1):
        row = y * w * 3
        out.extend(rgb[row + x0 * 3 : row + x1 * 3])
    return bytes(out)


def bright_bbox(rgb, w, h, x0, y0, x1, y1, thresh=140):
    min_x, max_x = w, -1
    min_y, max_y = h, -1
    lit = 0
    for y in range(max(0, y0), min(h, y1)):
        row = y * w * 3
        for x in range(max(0, x0), min(w, x1)):
            r, g, b = rgb[row + x * 3], rgb[row + x * 3 + 1], rgb[row + x * 3 + 2]
            if max(r, g, b) >= thresh:
                lit += 1
                if x < min_x: min_x = x
                if x > max_x: max_x = x
                if y < min_y: min_y = y
                if y > max_y: max_y = y
    if lit == 0:
        return None
    return (min_x, min_y, max_x - min_x + 1, max_y - min_y + 1, lit)


def last_trace(log_text):
    matches = re.findall(
        r"TRACE builders=(\d+) commits=(\d+) layouts=(\d+) reshapes=(\d+) "
        r"draws=(\d+) uploads=(\d+) frames=(\d+) actions=(\d+) idle_waits=(\d+)",
        log_text,
    )
    if not matches:
        return None
    keys = ["builders", "commits", "layouts", "reshapes", "draws", "uploads", "frames", "actions", "idle_waits"]
    return {k: int(v) for k, v in zip(keys, matches[-1])}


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


def main():
    if not os.path.exists(BIN):
        raise SystemExit(f"Missing binary {BIN}; run `zig build` first.")
    for tool in ("Xvfb", "xdotool", "import"):
        if shutil.which(tool) is None:
            raise SystemExit(f"Missing required tool: {tool}")

    display = ":99"
    # Pick a free X display number.
    for cand in range(99, 120):
        if not os.path.exists(f"/tmp/.X{cand}-lock"):
            display = f":{cand}"
            break

    tmpdir = tempfile.mkdtemp(prefix="zer0-counter-x11-")
    log_path = os.path.join(tmpdir, "counter.log")
    out_dir = os.path.abspath(os.path.join(tmpdir, "shots"))
    os.makedirs(out_dir, exist_ok=True)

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

        app = subprocess.Popen([BIN, "--trace"], env=env, stdout=log_file, stderr=subprocess.STDOUT)
        try:
            wid = wait_for_window(env, app.pid)
        except Exception:
            log_file.flush()
            print("counter.log:\n" + read_log(log_path), file=sys.stderr)
            raise
        wait_first_frame(log_path)
        run(["xdotool", "windowmove", wid, "100", "100"], env=env)
        run(["xdotool", "windowfocus", "--sync", wid], env=env)
        time.sleep(0.5)

        log_text = read_log(log_path)
        assert "zer0 x11 / Vulkan /" in log_text, f"Expected X11 Vulkan backend, got:\n{log_text}"
        print(f"Backend: {log_text.splitlines()[0]}")

        def snap(name):
            p = os.path.join(out_dir, f"{name}.ppm")
            w, h, rgb = capture_ppm(env, wid, p)
            # Numeric glyph region centered around card readout (tight around the digits so buttons are excluded).
            rx0, ry0, rx1, ry1 = w // 2 - 90, h // 2 - 48, w // 2 + 90, h // 2 + 44
            return w, h, rgb, crop_bytes(rgb, w, h, rx0, ry0, rx1, ry1), bright_bbox(rgb, w, h, rx0, ry0, rx1, ry1)

        # Save a PNG of initial state too so a human/agent can inspect visually!
        init_ppm = os.path.join(out_dir, "init.ppm")
        w, h, rgb, num_0, bb_0 = snap("init")
        init_png = os.path.join(tmpdir, "counter_0.png")
        run(["convert", init_ppm, init_png], env=env, check=False)
        t0 = last_trace(read_log(log_path))
        print(f"0 (init): size={w}x{h} bbox={bb_0} trace={t0}")
        assert bb_0 is not None, "Numeric glyph region for '0' is empty!"

        # Window-relative button centers (card centered in 480x360:
        # controls row has [-] 68px, gap 12, [+] 68px, gap 12, [Reset] 104px => total 264px => left=108
        # [-] center ~ (142, 260), [+] center ~ (222, 260), [Reset] center ~ (320, 260))
        def click(rx, ry):
            run(["xdotool", "mousemove", "--window", wid, str(rx), str(ry)], env=env)
            time.sleep(0.05)
            run(["xdotool", "mousedown", "1"], env=env)
            time.sleep(0.05)
            run(["xdotool", "mouseup", "1"], env=env)
            time.sleep(0.25)

        # 1. Click disabled Reset while count == 0 -> MUST stay 0!
        click(320, 260)
        _, _, _, num_after_dis, _ = snap("after_disabled_reset")
        assert num_after_dis == num_0, "Disabled Reset changed numeric glyph region!"
        t_dis = last_trace(read_log(log_path))
        assert t_dis["actions"] == 0, f"Disabled Reset dispatched action: {t_dis}"
        print(f"PASS [disabled_reset_noop]: actions={t_dis['actions']}")

        # 2. Click Increment (+) -> 0 -> 1.
        click(222, 260)
        _, _, _, num_1, bb_1 = snap("after_inc_1")
        assert num_1 != num_0, "Click '+' did not change numeric glyph region (0->1)!"
        t1 = last_trace(read_log(log_path))
        assert t1["actions"] == 1 and t1["builders"] == 1, f"Unexpected trace 0->1: {t1}"
        print(f"PASS [click_0_to_1]: bbox={bb_1} builders={t1['builders']} layouts={t1['layouts']} reshapes={t1['reshapes']}")

        # 3. Click Increment (+) -> 1 -> 2.
        click(222, 260)
        _, _, _, num_2, bb_2 = snap("after_inc_2")
        assert num_2 != num_1, "Click '+' did not change numeric glyph region (1->2)!"
        t2 = last_trace(read_log(log_path))
        assert t2["actions"] == 2 and t2["builders"] == 1, f"Unexpected trace 1->2: {t2}"
        print(f"PASS [click_1_to_2]: bbox={bb_2} builders={t2['builders']} layouts={t2['layouts']} reshapes={t2['reshapes']}")

        # 4. Keyboard Space & Enter on focused '+' -> 2 -> 3 -> 4.
        run(["xdotool", "key", "--window", wid, "space"], env=env)
        time.sleep(0.25)
        _, _, _, num_3, _ = snap("after_space_3")
        assert num_3 != num_2, "Space did not change numeric glyph region (2->3)!"
        run(["xdotool", "key", "--window", wid, "Return"], env=env)
        time.sleep(0.25)
        _, _, _, num_4, _ = snap("after_enter_4")
        assert num_4 != num_3, "Enter did not change numeric glyph region (3->4)!"
        t4 = last_trace(read_log(log_path))
        assert t4["actions"] == 4 and t4["builders"] == 1, f"Unexpected trace after Space/Enter: {t4}"
        print(f"PASS [keyboard_space_enter_2_to_4]: actions={t4['actions']} builders={t4['builders']}")

        # 5. Drag-out cancel: mousedown on '+', move outside button, mouseup -> stays 4!
        run(["xdotool", "mousemove", "--window", wid, "222", "260"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousedown", "1"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousemove", "--window", wid, "40", "40"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mouseup", "1"], env=env)
        time.sleep(0.25)
        _, _, _, num_cancel, _ = snap("after_drag_cancel")
        assert num_cancel == num_4, "Drag-out release changed numeric glyph region!"
        tc = last_trace(read_log(log_path))
        assert tc["actions"] == 4, f"Drag-out dispatched action: {tc}"
        print(f"PASS [drag_out_cancelled]: actions={tc['actions']}")

        # 6. Shift+Tab to '-', Space -> 4 -> 3 (matches num_3!).
        run(["xdotool", "key", "--window", wid, "shift+Tab"], env=env)
        time.sleep(0.1)
        run(["xdotool", "key", "--window", wid, "space"], env=env)
        time.sleep(0.25)
        _, _, _, num_dec3, _ = snap("after_shift_tab_dec_3")
        assert num_dec3 == num_3, "Shift+Tab + Space on '-' did not return readout to exact '3' pixels!"
        print("PASS [shift_tab_decrement_to_3_exact]")

        # 7. Tab back to '+', press Return 7 times -> 3 -> 9 -> 10 (reflow check!).
        run(["xdotool", "key", "--window", wid, "Tab"], env=env)
        time.sleep(0.1)
        for _ in range(6):
            run(["xdotool", "key", "--window", wid, "Return"], env=env)
            time.sleep(0.08)
        time.sleep(0.25)
        _, _, _, num_9, bb_9 = snap("at_9")
        run(["xdotool", "key", "--window", wid, "Return"], env=env)
        time.sleep(0.25)
        _, _, _, num_10, bb_10 = snap("at_10")
        assert num_10 != num_9, "9->10 did not update numeric glyph region!"
        assert bb_10[2] > bb_9[2] + 10, f"Expected '10' glyph bbox wider than '9': bb_9={bb_9}, bb_10={bb_10}"
        print(f"PASS [reflow_9_to_10]: w9={bb_9[2]}px -> w10={bb_10[2]}px")
        run(["convert", os.path.join(out_dir, "at_10.ppm"), os.path.join(tmpdir, "counter_10.png")], env=env, check=False)

        # 8. Resize 480x360 -> 640x460 and verify readout stays visible and centered!
        run(["xdotool", "windowsize", "--sync", wid, "640", "460"], env=env)
        time.sleep(0.4)
        rw, rh, _, num_res, bb_res = snap("resized_640x460")
        assert (rw, rh) == (640, 460) and bb_res is not None, f"Resize failed: {rw}x{rh} bb={bb_res}"
        # Verify the centered numeric readout matches the '10' glyph dimensions cleanly (not clipped or merged with buttons).
        assert abs(bb_res[2] - bb_10[2]) <= 4 and abs(bb_res[3] - bb_10[3]) <= 4, (
            f"Resized numeric bbox drifted from '10' glyph bbox: bb_10={bb_10}, bb_res={bb_res}"
        )
        print(f"PASS [resize_640x460]: size={rw}x{rh} bbox={bb_res}")
        run(["convert", os.path.join(out_dir, "resized_640x460.ppm"), os.path.join(tmpdir, "counter_640x460.png")], env=env, check=False)

        # 9. Tab to reactively enabled Reset -> Enter -> returns to 0!
        run(["xdotool", "windowsize", "--sync", wid, "480", "360"], env=env)
        time.sleep(0.3)
        run(["xdotool", "key", "--window", wid, "Tab"], env=env)
        time.sleep(0.1)
        run(["xdotool", "key", "--window", wid, "Return"], env=env)
        time.sleep(0.25)
        _, _, _, num_reset, _ = snap("after_reset_0")
        assert num_reset == num_0, "Reset did not return numeric glyph region to exact initial '0' pixels!"
        t_res = last_trace(read_log(log_path))
        print(f"PASS [reactive_reset_to_0_exact]: trace={t_res}")

        # 10. Quiescence check: no new frames drawn while idle for 0.8s!
        t_idle_a = last_trace(read_log(log_path))
        time.sleep(0.8)
        t_idle_b = last_trace(read_log(log_path))
        assert t_idle_a["frames"] == t_idle_b["frames"], f"Window kept redrawing while idle: {t_idle_a['frames']} -> {t_idle_b['frames']}"
        print(f"PASS [quiescence]: frames stayed flat at {t_idle_b['frames']} over 0.8s idle")
        print(f"Saved screenshots in: {tmpdir}")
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


if __name__ == "__main__":
    main()
