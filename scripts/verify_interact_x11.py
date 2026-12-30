#!/usr/bin/env python3
"""Repeatable external X11 + Xvfb + xdotool verification for `zer0-interact`.

Verifies:
1. Tab forward through ALL 8 items, inner draggable, nested Sub 1..4, and main
   handle: checks actual visible sky-blue focus ring (`0x38bdf8`) inside the
   scroll viewport on every item (never identical Tab 4/5 frames).
2. Return on auto-scrolled Item 5 activates it visibly.
3. Shift+Tab returns focus cleanly back to Item 1 at the top.
4. Intentional wheel scroll away from focused Item 1 + Return reveals first
   without blind hidden activation; second Return activates visibly.
5. Click after auto-scrolling targets the visibly displayed row.
6. Main handle click (< 6px) activates once; drag 260->320 commits (+60px).
7. Drag 320->360 + Escape while held + release restores pre-gesture 320 (NOT 0!)
   without closing window or clicking.
8. Actual departure outside native client area (screen 20,20 while window is at
   100,100) cleans up capture with zero synthetic -10000 jump and zero stale click.
9. Keyboard ArrowRight moves focused handle cleanly without rebuilding.
10. Idle quiescence (`frames` flat over 0.8s idle).
"""
import os
import re
import shutil
import subprocess
import tempfile
import time

BIN = os.path.abspath("zig-out/bin/zer0-interact")
LVP_ICD = next((p for p in ("/usr/share/vulkan/icd.d/lvp_icd.x86_64.json", "/usr/share/vulkan/icd.d/lvp_icd.json") if os.path.exists(p)), "/usr/share/vulkan/icd.d/lvp_icd.json")


def run(cmd, env=None, check=True):
    return subprocess.run(cmd, env=env, check=check, capture_output=True, text=True)


def wait_for_window(env, timeout=8.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        for args in (
            ["xdotool", "search", "--onlyvisible", "--name", "Scroll & Drag"],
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
    assert len(rgb) == w * h * 3
    return w, h, rgb


def crop_bytes(rgb, w, h, x0, y0, x1, y1):
    out = bytearray()
    for y in range(max(0, y0), min(h, y1)):
        row = y * w * 3
        out.extend(rgb[row + max(0, x0) * 3 : row + min(w, x1) * 3])
    return bytes(out)


def focus_ring_bbox(rgb, w, h, x0, y0, x1, y1):
    # Focus ring color is sky-blue #38bdf8 => (56, 189, 248).
    min_x, max_x, min_y, max_y, n = w, -1, h, -1, 0
    for y in range(max(0, y0), min(h, y1)):
        row = y * w * 3
        for x in range(max(0, x0), min(w, x1)):
            r, g, b = rgb[row + x * 3], rgb[row + x * 3 + 1], rgb[row + x * 3 + 2]
            if r < 110 and g > 140 and b > 200:
                n += 1
                min_x = min(min_x, x)
                max_x = max(max_x, x)
                min_y = min(min_y, y)
                max_y = max(max_y, y)
    if n < 80:
        return None
    return (min_x, min_y, max_x - min_x + 1, max_y - min_y + 1, n)


def blue_handle_center(rgb, w, h, y_min=320):
    sx = sy = n = 0
    for y in range(y_min, h):
        row = y * w * 3
        for x in range(w):
            r, g, b = rgb[row + x * 3], rgb[row + x * 3 + 1], rgb[row + x * 3 + 2]
            if b > 150 and b > r + 80:
                sx += x
                sy += y
                n += 1
    assert n > 500, f"Could not find main draggable handle in y>={y_min} (found {n} blue px)"
    return round(sx / n), round(sy / n), n


def last_trace(text):
    m = re.findall(
        r"TRACE builders=(\d+) commits=(\d+) layouts=(\d+) reshapes=(\d+) "
        r"draws=(\d+) uploads=(\d+) frames=(\d+) actions=(\d+) idle_waits=(\d+) "
        r"drags=(\d+) cancels=(\d+) scrolls=(\d+)",
        text,
    )
    if not m:
        return None
    keys = [
        "builders", "commits", "layouts", "reshapes", "draws",
        "uploads", "frames", "actions", "idle_waits", "drags", "cancels", "scrolls",
    ]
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


def main():
    if not os.path.exists(BIN):
        raise SystemExit(f"Missing {BIN}; run `zig build` first.")
    for tool in ("Xvfb", "xdotool", "import"):
        if shutil.which(tool) is None:
            raise SystemExit(f"Missing required tool: {tool}")

    display = ":103"
    for cand in range(103, 140):
        if not os.path.exists(f"/tmp/.X{cand}-lock"):
            display = f":{cand}"
            break

    tmpdir = tempfile.mkdtemp(prefix="zer0-interact-x11-")
    log_path = os.path.join(tmpdir, "interact.log")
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
        wid = wait_for_window(env)
        wait_first_frame(log_path)
        run(["xdotool", "windowmove", wid, "100", "100"], env=env)
        run(["xdotool", "mousemove", "10", "10"], env=env)
        run(["xdotool", "windowfocus", "--sync", wid], env=env)
        time.sleep(0.45)

        log_text = read_log(log_path)
        assert "zer0 x11 / Vulkan /" in log_text, f"Expected X11 Vulkan backend, got:\n{log_text}"
        print(f"Backend: {log_text.splitlines()[0]}")

        def shot(name):
            ppm = os.path.join(tmpdir, f"{name}.ppm")
            w, h, rgb = capture_ppm(env, wid, ppm)
            png = os.path.join(tmpdir, f"{name}.png")
            run(["convert", ppm, png], env=env, check=False)
            return w, h, rgb, png

        w, h, rgb0, png0 = shot("init")
        hx0, hy0, _ = blue_handle_center(rgb0, w, h)
        # Scroll well bounding box for 520x420 layout (~ x=54..466, y=144..294).
        well_box = (52, 140, 468, 298)
        stats_box = (80, 75, 440, 140)
        print(f"init: size={w}x{h} handle=({hx0},{hy0}) shot={png0}")

        # 1. Tab through ALL 8 items + inner_drag + Sub 1..4 (13 tabs total) + main handle (14th).
        # Verify every item shows a visible sky-blue focus ring inside the viewport!
        tab_rings = []
        tab_wells = []
        tab_5_png = None
        tab_sub4_png = None
        for idx in range(1, 15):
            run(["xdotool", "key", "--window", wid, "Tab"], env=env)
            time.sleep(0.14)
            _, _, rgb_t, png_t = shot(f"tab_{idx}")
            region = well_box if idx <= 13 else (0, 315, w, h)
            ring = focus_ring_bbox(rgb_t, w, h, *region)
            assert ring is not None, f"Tab {idx} focus ring is NOT visible! shot={png_t}"
            if idx <= 13:
                well_bytes = crop_bytes(rgb_t, w, h, *well_box)
                if idx > 1:
                    assert well_bytes != tab_wells[-1], f"Tab {idx} produced identical scroll well pixels as Tab {idx-1}!"
                tab_wells.append(well_bytes)
            tab_rings.append(ring)
            if idx == 5:
                tab_5_png = png_t
            if idx == 13:
                tab_sub4_png = png_t
        t_tabs = last_trace(read_log(log_path))
        assert t_tabs["scrolls"] > 0, f"Tab traversal never auto-scrolled: {t_tabs}"
        print(f"PASS [tab_all_14_rings_visible]: scrolls={t_tabs['scrolls']} tab5={tab_5_png} sub4={tab_sub4_png}")

        # 2. Shift+Tab back to Item 5 (9 Shift+Tabs from handle #14 -> #5) and press Return!
        for _ in range(9):
            run(["xdotool", "key", "--window", wid, "shift+Tab"], env=env)
            time.sleep(0.08)
        time.sleep(0.15)
        _, _, rgb_st5, _ = shot("shift_tab_item5")
        assert focus_ring_bbox(rgb_st5, w, h, *well_box) is not None, "Shift+Tab to Item 5 ring missing!"
        stats_before_item5 = crop_bytes(rgb_st5, w, h, *stats_box)
        run(["xdotool", "key", "--window", wid, "Return"], env=env)
        time.sleep(0.2)
        _, _, rgb_after5, _ = shot("after_item5_enter")
        stats_after_item5 = crop_bytes(rgb_after5, w, h, *stats_box)
        t_i5 = last_trace(read_log(log_path))
        assert stats_after_item5 != stats_before_item5 and t_i5["actions"] == 1, f"Item 5 Enter failed: {t_i5}"
        print(f"PASS [shift_tab_item5_activate]: actions={t_i5['actions']}")

        # 3. Shift+Tab back to Item 1 (4 Shift+Tabs), then wheel scroll away intentionally.
        for _ in range(4):
            run(["xdotool", "key", "--window", wid, "shift+Tab"], env=env)
            time.sleep(0.08)
        run(["xdotool", "mousemove", "--window", wid, "240", "220"], env=env)
        time.sleep(0.05)
        for _ in range(5):
            run(["xdotool", "click", "5"], env=env)
            time.sleep(0.06)
        time.sleep(0.2)
        _, _, rgb_away, _ = shot("scrolled_away_from_item1")
        assert focus_ring_bbox(rgb_away, w, h, *well_box) is None, "Item 1 ring should be scrolled out of view!"
        t_away = last_trace(read_log(log_path))
        # Press Return while focused Item 1 is intentionally scrolled away -> reveals FIRST, NO hidden activation!
        run(["xdotool", "key", "--window", wid, "Return"], env=env)
        time.sleep(0.2)
        _, _, rgb_rev, _ = shot("revealed_item1")
        t_rev = last_trace(read_log(log_path))
        assert t_rev["actions"] == t_away["actions"], f"Hidden Return activated scrolled-away Item 1! {t_away} -> {t_rev}"
        assert focus_ring_bbox(rgb_rev, w, h, *well_box) is not None, "Return on hidden Item 1 did not reveal focus ring!"
        # Second Return activates visibly!
        run(["xdotool", "key", "--window", wid, "Return"], env=env)
        time.sleep(0.2)
        t_act1 = last_trace(read_log(log_path))
        assert t_act1["actions"] == t_rev["actions"] + 1, f"Second Return did not activate revealed Item 1: {t_act1}"
        print(f"PASS [hidden_enter_reveals_then_activates]: actions={t_act1['actions']}")

        # 4. Click after automatic scrolling (top visible row = Item 1).
        run(["xdotool", "mousemove", "--window", wid, "240", "178"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousedown", "1"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mouseup", "1"], env=env)
        time.sleep(0.2)
        t_click = last_trace(read_log(log_path))
        assert t_click["actions"] == t_act1["actions"] + 1, f"Post-autoscroll click failed: {t_click}"
        print(f"PASS [click_after_autoscroll]: actions={t_click['actions']}")

        # 5. Click main handle (< 6px) activates once, zero drags.
        run(["xdotool", "mousemove", "--window", wid, str(hx0), str(hy0)], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousedown", "1"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mouseup", "1"], env=env)
        time.sleep(0.2)
        t_hc = last_trace(read_log(log_path))
        assert t_hc["actions"] == t_click["actions"] + 1 and t_hc["drags"] == 0, f"Handle click failed: {t_hc}"
        print(f"PASS [handle_click_no_drag]: actions={t_hc['actions']} drags={t_hc['drags']}")

        # 6. Drag 260 -> 320 commits (+60px) without clicking!
        run(["xdotool", "mousemove", "--window", wid, str(hx0), str(hy0)], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousedown", "1"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousemove", "--window", wid, str(hx0 + 60), str(hy0)], env=env)
        time.sleep(0.08)
        run(["xdotool", "mouseup", "1"], env=env)
        time.sleep(0.25)
        _, _, rgb_d1, png_d1 = shot("drag_60")
        hx1, hy1, _ = blue_handle_center(rgb_d1, w, h)
        td1 = last_trace(read_log(log_path))
        assert abs((hx1 - hx0) - 60) <= 3 and td1["drags"] == 1 and td1["actions"] == t_hc["actions"], f"Drag 1 failed: {hx0}->{hx1}, {td1}"
        print(f"PASS [drag_commit_60]: cx={hx0}->{hx1} drags={td1['drags']}")

        # 7. Drag 320 -> 360, press Escape while held, release -> MUST restore 320 (NOT 0!)!
        run(["xdotool", "mousemove", "--window", wid, str(hx1), str(hy1)], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousedown", "1"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousemove", "--window", wid, str(hx1 + 40), str(hy1)], env=env)
        time.sleep(0.08)
        run(["xdotool", "key", "--window", wid, "Escape"], env=env)
        time.sleep(0.15)
        run(["xdotool", "mouseup", "1"], env=env)
        time.sleep(0.25)
        assert app.poll() is None, "Escape mid-drag closed window!"
        _, _, rgb_esc, png_esc = shot("drag_escape_restored")
        hx_esc, _, _ = blue_handle_center(rgb_esc, w, h)
        tesc = last_trace(read_log(log_path))
        assert abs(hx_esc - hx1) <= 3, f"Escape did not restore baseline {hx1} (got {hx_esc})! shot={png_esc}"
        assert tesc["cancels"] == 1 and tesc["actions"] == td1["actions"], f"Escape cancel trace wrong: {tesc}"
        print(f"PASS [escape_restores_baseline_60]: cx={hx_esc} (baseline {hx1}) cancels={tesc['cancels']} shot={png_esc}")

        # 8. Actual departure outside native client area (window sits at 100,100; move to screen 20,20)!
        # 8a. Press without drag, leave native window to screen (20,20), release -> NO stale click!
        run(["xdotool", "mousemove", "--window", wid, str(hx_esc), str(hy1)], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousedown", "1"], env=env)
        time.sleep(0.05)
        run(["xdotool", "mousemove", "20", "20"], env=env)
        time.sleep(0.08)
        run(["xdotool", "mouseup", "1"], env=env)
        time.sleep(0.25)
        _, _, rgb_dep, _ = shot("after_depart_outside")
        hx_dep, _, _ = blue_handle_center(rgb_dep, w, h)
        tdep = last_trace(read_log(log_path))
        # Must NOT have jumped to -120 (synthetic -10000 delta) and must NOT have clicked!
        assert hx_dep > hx0 - 125 and tdep["actions"] == tesc["actions"], f"Depart-outside failed: hx={hx_dep}, {tdep}"
        print(f"PASS [depart_native_client_area]: hx={hx_dep} actions={tdep['actions']}")

        # 9. Keyboard ArrowRight preserves committed position without rebuilding!
        run(["xdotool", "key", "--window", wid, "Right"], env=env)
        time.sleep(0.08)
        run(["xdotool", "key", "--window", wid, "Right"], env=env)
        time.sleep(0.25)
        _, _, rgb_kb, _ = shot("after_arrow_right")
        hx_kb, _, _ = blue_handle_center(rgb_kb, w, h)
        tkb = last_trace(read_log(log_path))
        assert hx_kb - hx_dep >= 20 and tkb["builders"] == 1, f"ArrowRight failed: {hx_dep}->{hx_kb}, {tkb}"
        print(f"PASS [keyboard_arrow_drag]: dx={hx_kb - hx_dep}px builders={tkb['builders']}")

        # 10. Quiescence check.
        ta = last_trace(read_log(log_path))
        time.sleep(0.8)
        tb = last_trace(read_log(log_path))
        assert ta["frames"] == tb["frames"], f"Window redrew while idle: {ta['frames']} -> {tb['frames']}"
        print(f"PASS [quiescence]: frames stayed flat at {tb['frames']} over 0.8s idle")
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
