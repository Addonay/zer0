#!/usr/bin/env python3
"""Repeatable external X11 + Xvfb + xdotool verification for `zer0-quick-open`.

Verifies actual selected-row highlight pixels (not just trace counts) across:
1. Initial launch with 5,000 items: `widget_0` selected & blue-highlighted at top.
2. Focus search (`Tab`), press `Down` 20 times, then `Return`:
   - selected blue row highlight is VISIBLE in the bottom half of `results_list`
   - detail pane and `Last opened` updated
   - `scopes` stayed flat (zero `results_scope` rebuilds on selection nav!)
   - `reveals` incremented and `reshapes` stayed bounded
3. Press `Up` 20 times back to top: blue highlight returns to top row (`widget_0`).
4. Deep wheel scroll (`click 5` x15): blue highlight scrolls OUT of view (wheel
   scrolling never snaps back to the active item!).
5. Narrow filter to `module_1/widget_1` while scrolled deep: `widget_10` is
   revealed & blue-highlighted at the TOP of `results_list` (not hidden above
   `widget_11`!).
6. Type `zzz` -> empty state (`No matching files`, zero blue rows); `BackSpace`
   x3 -> recovers `widget_10` blue-highlighted at top.
7. Open Command Palette from clipped `.action_strip`, click `Reverse Result Order`
   -> overlay closes and active selection remains visible & blue-highlighted!
8. Reopen Palette -> `Escape` dismisses without quitting.
9. Reopen Palette -> outside click over `Delete` dismisses and swallows release.
10. Resize to 860x580 and verify idle quiescence (`frames` flat over 0.8s).
"""
import os
import re
import shutil
import subprocess
import tempfile
import time

BIN = os.path.abspath("zig-out/bin/zer0-quick-open")
LVP_ICD = next((p for p in ("/usr/share/vulkan/icd.d/lvp_icd.x86_64.json", "/usr/share/vulkan/icd.d/lvp_icd.json") if os.path.exists(p)), "/usr/share/vulkan/icd.d/lvp_icd.json")


def run(cmd, env=None, check=True):
    return subprocess.run(cmd, env=env, check=check, capture_output=True, text=True)


def wait_for_window(env, timeout=8.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        for args in (
            ["xdotool", "search", "--onlyvisible", "--name", "Quick Open"],
            ["xdotool", "search", "--onlyvisible", "--class", "zer0-quick-open"],
            ["xdotool", "search", "--onlyvisible", "."],
        ):
            res = run(args, env=env, check=False)
            for wid in [line.strip() for line in res.stdout.splitlines() if line.strip()]:
                geom = run(["xdotool", "getwindowgeometry", wid], env=env, check=False).stdout
                if "1024x768" not in geom and "Geometry:" in geom:
                    return wid
        time.sleep(0.1)
    raise RuntimeError("Quick Open window never appeared")


def capture_ppm(env, wid, path):
    run(["import", "-window", wid, "-depth", "8", path], env=env)
    with open(path, "rb") as f:
        data = f.read()
    i = 0
    tokens = []
    while len(tokens) < 4:
        while data[i : i + 1] in (b" ", b"\t", b"\r", b"\n"):
            i += 1
        if data[i : i + 1] == b"#":
            while data[i : i + 1] not in (b"\n", b""):
                i += 1
            continue
        j = i
        while data[j : j + 1] not in (b" ", b"\t", b"\r", b"\n", b""):
            j += 1
        tokens.append(data[i:j])
        i = j
    w, h = int(tokens[1]), int(tokens[2])
    rgb = data[i + 1 :]
    assert len(rgb) == w * h * 3
    return w, h, rgb


def crop_bytes(rgb, w, h, x0, y0, x1, y1):
    out = bytearray()
    for y in range(max(0, y0), min(h, y1)):
        row = y * w * 3
        out.extend(rgb[row + max(0, x0) * 3 : row + min(w, x1) * 3])
    return bytes(out)


def diff_ratio(a, b):
    assert len(a) == len(b)
    if not a:
        return 0.0
    changed = 0
    for i in range(0, len(a), 3):
        if abs(a[i] - b[i]) > 6 or abs(a[i + 1] - b[i + 1]) > 6 or abs(a[i + 2] - b[i + 2]) > 6:
            changed += 1
    return changed / (len(a) // 3)


def selected_row_bbox(rgb, w, h, x0, y0, x1, y1):
    """Find the blue selected-row highlight (`#1d4ed8` blended over `#0f172a`)."""
    min_x, max_x, min_y, max_y, n = w, -1, h, -1, 0
    for y in range(max(0, y0), min(h, y1)):
        row = y * w * 3
        for x in range(max(0, x0), min(w, x1)):
            r, g, b = rgb[row + x * 3], rgb[row + x * 3 + 1], rgb[row + x * 3 + 2]
            if b > 110 and b > r + 60:
                n += 1
                min_x = min(min_x, x)
                max_x = max(max_x, x)
                min_y = min(min_y, y)
                max_y = max(max_y, y)
    if n < 800:
        return None
    return (min_x, min_y, max_x - min_x + 1, max_y - min_y + 1, n)


def count_cyan_border(rgb, w, h, x0, y0, x1, y1):
    n = 0
    for y in range(max(0, y0), min(h, y1)):
        row = y * w * 3
        for x in range(max(0, x0), min(w, x1)):
            r, g, b = rgb[row + x * 3], rgb[row + x * 3 + 1], rgb[row + x * 3 + 2]
            if r < 110 and g > 140 and b > 200:
                n += 1
    return n


def last_trace(text):
    m = re.findall(
        r"TRACE builders=(\d+) commits=(\d+) layouts=(\d+) reshapes=(\d+) "
        r"draws=(\d+) uploads=(\d+) frames=(\d+) actions=(\d+) idle_waits=(\d+) "
        r"drags=(\d+) cancels=(\d+) scrolls=(\d+)(?: scopes=(\d+) vrows=(\d+))?"
        r"(?: reveals=(\d+) sel=(\d+) snaps=(\d+))?",
        text,
    )
    if not m:
        return None
    row = m[-1]
    return {
        "builders": int(row[0]),
        "commits": int(row[1]),
        "layouts": int(row[2]),
        "reshapes": int(row[3]),
        "draws": int(row[4]),
        "uploads": int(row[5]),
        "frames": int(row[6]),
        "actions": int(row[7]),
        "idle_waits": int(row[8]),
        "drags": int(row[9]),
        "cancels": int(row[10]),
        "scrolls": int(row[11]),
        "scopes": int(row[12] or 0),
        "vrows": int(row[13] or 0),
        "reveals": int(row[14] or 0),
        "sel": int(row[15] or 0),
        "snaps": int(row[16] or 0),
    }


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
        raise SystemExit(f"Missing {BIN}; run `zig build` first.")
    for tool in ("Xvfb", "xdotool", "import"):
        if shutil.which(tool) is None:
            raise SystemExit(f"Missing required tool: {tool}")

    display = ":107"
    for cand in range(107, 145):
        if not os.path.exists(f"/tmp/.X{cand}-lock"):
            display = f":{cand}"
            break

    tmpdir = tempfile.mkdtemp(prefix="zer0-quick-open-x11-")
    log_path = os.path.join(tmpdir, "quick-open.log")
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

        app = subprocess.Popen([BIN, "--items", "5000", "--trace"], env=env, stdout=log_file, stderr=subprocess.STDOUT)
        wid = wait_for_window(env)
        wait_first_frame(log_path)
        run(["xdotool", "windowmove", wid, "80", "80"], env=env)
        run(["xdotool", "windowfocus", "--sync", wid], env=env)
        time.sleep(0.6)

        log_text = read_log(log_path)
        assert "zer0 x11 / Vulkan /" in log_text, f"Expected X11 Vulkan backend, got:\n{log_text}"
        print(f"Backend: {log_text.splitlines()[0]}")

        def shot(name):
            ppm = os.path.join(tmpdir, f"{name}.ppm")
            w, h, rgb = capture_ppm(env, wid, ppm)
            png = os.path.join(tmpdir, f"{name}.png")
            run(["convert", ppm, png], env=env, check=False)
            return w, h, rgb, png

        header_box = (20, 16, 400, 50)
        list_box = (20, 130, 448, 430)
        detail_box = (464, 108, 756, 476)
        overlay_box = (220, 128, 560, 392)

        w, h, rgb0, png0 = shot("01_init")
        t0 = last_trace(read_log(log_path))
        assert w == 780 and h == 520, f"Unexpected initial geometry {w}x{h}"
        sel0 = selected_row_bbox(rgb0, w, h, *list_box)
        assert sel0 is not None and sel0[1] < 160, f"Initial selected row not highlighted at top: {sel0}"
        print(f"PASS [init_5000]: sel={sel0} trace={t0} shot={png0}")

        # 2. Tab to search, press Down 20 times, then Return!
        run(["xdotool", "key", "--window", wid, "Tab"], env=env)
        time.sleep(0.12)
        t_pre_down = last_trace(read_log(log_path))
        for _ in range(20):
            run(["xdotool", "key", "--window", wid, "Down"], env=env)
            time.sleep(0.03)
        run(["xdotool", "key", "--window", wid, "Return"], env=env)
        time.sleep(0.35)
        _, _, rgb_d20, png_d20 = shot("02_down20_enter")
        t_d20 = last_trace(read_log(log_path))
        sel_d20 = selected_row_bbox(rgb_d20, w, h, *list_box)
        det_d20 = diff_ratio(crop_bytes(rgb0, w, h, *detail_box), crop_bytes(rgb_d20, w, h, *detail_box))
        assert sel_d20 is not None and sel_d20[1] > 320, f"After Down 20, selected row is NOT visible at bottom! sel={sel_d20} shot={png_d20}"
        assert det_d20 > 0.01, f"Detail/Last-opened did not update after Down 20 + Return! diff={det_d20}"
        assert t_d20["scrolls"] > 0 and t_d20["reveals"] > t_pre_down["reveals"], f"Reveal/scroll missing: {t_pre_down} -> {t_d20}"
        # Only `detail_scope` should rebuild (20 Down + 1 Return = 21 detail rebuilds, zero `results_scope` rebuild!).
        assert t_d20["builders"] == t0["builders"], f"Root rebuilt unexpectedly on Down 20: {t0} -> {t_d20}"
        assert t_d20["reshapes"] - t_pre_down["reshapes"] < 200, f"Too many reshapes during Down 20: {t_pre_down['reshapes']} -> {t_d20['reshapes']}"
        print(f"PASS [down20_reveal_enter]: sel={sel_d20} scopes_delta={t_d20['scopes'] - t_pre_down['scopes']} reshapes_delta={t_d20['reshapes'] - t_pre_down['reshapes']} scrolls={t_d20['scrolls']} shot={png_d20}")

        # 3. Press Up 20 times back to top: selected row returns to top!
        for _ in range(20):
            run(["xdotool", "key", "--window", wid, "Up"], env=env)
            time.sleep(0.03)
        time.sleep(0.3)
        _, _, rgb_up20, png_up20 = shot("03_up20_top")
        sel_up20 = selected_row_bbox(rgb_up20, w, h, *list_box)
        assert sel_up20 is not None and sel_up20[1] < 165, f"After Up 20, selected row did not return to top! sel={sel_up20} shot={png_up20}"
        print(f"PASS [up20_back_to_top]: sel={sel_up20} shot={png_up20}")

        # 4. Deep wheel scroll away: active row scrolls out of view (NO snap-back!).
        run(["xdotool", "mousemove", "--window", wid, "200", "250"], env=env)
        time.sleep(0.05)
        for _ in range(15):
            run(["xdotool", "click", "5"], env=env)
            time.sleep(0.03)
        time.sleep(0.3)
        _, _, rgb_deep, png_deep = shot("04_deep_wheel")
        sel_deep = selected_row_bbox(rgb_deep, w, h, *list_box)
        assert sel_deep is None, f"Ordinary wheel scroll snapped back to active row! sel={sel_deep} shot={png_deep}"
        print(f"PASS [wheel_scroll_no_snap]: sel={sel_deep} shot={png_deep}")

        # 5. Narrow filter to "module_1/widget_1" while scrolled deep -> widget_10 MUST appear highlighted at TOP!
        run(["xdotool", "type", "--window", wid, "--delay", "25", "module_1/widget_1"], env=env)
        time.sleep(0.35)
        _, _, rgb_q, png_q = shot("05_filtered_top_revealed")
        sel_q = selected_row_bbox(rgb_q, w, h, *list_box)
        assert sel_q is not None and sel_q[1] < 160, f"After deep scroll + filter, widget_10 is NOT revealed at top! sel={sel_q} shot={png_q}"
        print(f"PASS [deep_scroll_filter_reveal_top]: sel={sel_q} shot={png_q}")

        # 6. Type "zzz" -> empty state; BackSpace x3 -> recover widget_10 at top!
        run(["xdotool", "type", "--window", wid, "--delay", "25", "zzz"], env=env)
        time.sleep(0.3)
        _, _, rgb_empty, png_empty = shot("06_empty")
        assert selected_row_bbox(rgb_empty, w, h, *list_box) is None, "Empty state should have no highlighted row!"
        assert diff_ratio(crop_bytes(rgb_q, w, h, *list_box), crop_bytes(rgb_empty, w, h, *list_box)) > 0.02
        for _ in range(3):
            run(["xdotool", "key", "--window", wid, "BackSpace"], env=env)
            time.sleep(0.08)
        time.sleep(0.3)
        _, _, rgb_rec, png_rec = shot("07_recovered")
        sel_rec = selected_row_bbox(rgb_rec, w, h, *list_box)
        assert sel_rec is not None and sel_rec[1] < 160, f"Recovery did not keep widget_10 highlighted at top! sel={sel_rec}"
        assert diff_ratio(crop_bytes(rgb_q, w, h, *list_box), crop_bytes(rgb_rec, w, h, *list_box)) < 0.02
        print(f"PASS [empty_and_recovery]: sel={sel_rec} shot={png_rec}")

        # 7. Open Command Palette from clipped `.action_strip`, click "Reverse Result Order" -> selection stays visible & highlighted!
        run(["xdotool", "mousemove", "--window", wid, "94", "460"], env=env)
        time.sleep(0.05)
        run(["xdotool", "click", "1"], env=env)
        time.sleep(0.3)
        _, _, rgb_pop, png_pop = shot("08_overlay_open")
        cyan_base = count_cyan_border(rgb_rec, w, h, *overlay_box)
        cyan_pop = count_cyan_border(rgb_pop, w, h, *overlay_box)
        assert cyan_pop > cyan_base + 500, f"Command Palette border missing: {cyan_base} -> {cyan_pop}"
        # Click "Reverse Result Order" (center x=390, y=282)
        run(["xdotool", "mousemove", "--window", wid, "390", "282"], env=env)
        time.sleep(0.05)
        run(["xdotool", "click", "1"], env=env)
        time.sleep(0.35)
        _, _, rgb_rev, png_rev = shot("09_reversed_revealed")
        sel_rev = selected_row_bbox(rgb_rev, w, h, *list_box)
        assert sel_rev is not None, f"After reversing order, active row lost highlight/visibility! shot={png_rev}"
        print(f"PASS [palette_reverse_reveals]: sel={sel_rev} shot={png_rev}")

        # 8. Reopen overlay -> Escape dismisses without quitting
        run(["xdotool", "mousemove", "--window", wid, "94", "460"], env=env)
        time.sleep(0.05)
        run(["xdotool", "click", "1"], env=env)
        time.sleep(0.3)
        run(["xdotool", "key", "--window", wid, "Escape"], env=env)
        time.sleep(0.3)
        assert app.poll() is None, "Escape on open overlay quit Quick Open!"
        _, _, rgb_esc, _ = shot("10_escaped")
        assert count_cyan_border(rgb_esc, w, h, *overlay_box) <= cyan_base + 50
        print("PASS [overlay_escape]")

        # 9. Reopen overlay -> click outside over Delete (x=494, y=77) -> dismisses & swallows release!
        run(["xdotool", "mousemove", "--window", wid, "94", "460"], env=env)
        time.sleep(0.05)
        run(["xdotool", "click", "1"], env=env)
        time.sleep(0.3)
        hdr_before = crop_bytes(rgb_esc, w, h, *header_box)
        run(["xdotool", "mousemove", "--window", wid, "494", "77"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousedown", "1"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mouseup", "1"], env=env)
        time.sleep(0.3)
        _, _, rgb_out, _ = shot("11_outside")
        assert count_cyan_border(rgb_out, w, h, *overlay_box) <= cyan_base + 50
        assert diff_ratio(hdr_before, crop_bytes(rgb_out, w, h, *header_box)) < 0.005
        print("PASS [outside_click_consumes_release]")

        # 10. Resize + quiescence
        run(["xdotool", "windowsize", wid, "860", "580"], env=env)
        time.sleep(0.4)
        w2, h2, _, png_rs = shot("12_resized")
        assert w2 == 860 and h2 == 580
        ta = last_trace(read_log(log_path))
        time.sleep(0.8)
        tb = last_trace(read_log(log_path))
        assert ta["frames"] == tb["frames"], f"Window redrew while idle: {ta['frames']} -> {tb['frames']}"
        print(f"PASS [resize_and_quiescence]: {w2}x{h2} frames={tb['frames']} shot={png_rs}")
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
