#!/usr/bin/env bash
# End-to-end checks of zer0.os's own Wayland window frame (wl_frame.zig).
# Prints PASS/FAIL per check and exits non-zero when any check fails.
#
#   1. weston, headless: no xdg-decoration manager, so the frame must engage.
#      Mapping, subsurfaces, window geometry, content-sized resizes,
#      maximized/fullscreen layouts, runtime title/decoration changes, Vulkan
#      presentation, 2x scale, light/dark pixels in real screenshots.
#   2. sway, headless: grants server-side decorations, so nothing changes;
#      scripts/verify_os_wayland.sh must still pass (skip with --quick).
#   3. sway with `border csd` on the probe: the frame engages on a compositor
#      with a seat, so pointer routing, cursors, resize edges, buttons, move,
#      window menu and double-click are driven by a virtual pointer.
#
# Needs: weston, weston-screenshooter, sway, swaymsg, python3 with PIL, Mesa
# lavapipe Vulkan. Protocol traffic is read from WAYLAND_DEBUG=client.
set -u
cd "$(dirname "$0")/.."

quick=0
[ "${1:-}" = "--quick" ] && quick=1

fails=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); }
check() { # check NAME FILE PATTERN...  (all extended-regex patterns must match)
    local name=$1 file=$2
    shift 2
    for pat in "$@"; do
        if ! grep -Eq -- "$pat" "$file"; then
            fail "$name (missing: $pat)"
            return
        fi
    done
    pass "$name"
}
absent() { # absent NAME FILE PATTERN  (pattern must not match)
    if grep -Eq -- "$3" "$2"; then fail "$1 (found: $3)"; else pass "$1"; fi
}

for tool in weston weston-screenshooter sway swaymsg python3; do
    command -v "$tool" >/dev/null || { echo "missing tool: $tool"; exit 2; }
done

work=$(mktemp -d /tmp/zer0-verify-csd.XXXXXX)
export XDG_RUNTIME_DIR="$work/run"
mkdir -m 700 "$XDG_RUNTIME_DIR"
export LANG=C.UTF-8
unset WAYLAND_DISPLAY DISPLAY ZER0_THEME GTK_THEME
# Keep the real desktop out of it: its portal would decide the theme.
export DBUS_SESSION_BUS_ADDRESS="unix:path=$work/no-bus"
pids=()
cleanup() {
    for p in "${pids[@]}"; do kill "$p" 2>/dev/null && wait "$p" 2>/dev/null; done
    rm -rf "$work"
}
trap cleanup EXIT

echo "building probe and injector..."
zig build install >"$work/build.log" 2>&1 || { cat "$work/build.log"; exit 2; }
zig build-exe -lc --dep wl -Mroot=scripts/wayland_inject.zig -Mwl=src/os/linux/wl_proto.zig \
    -femit-bin="$work/inject" >>"$work/build.log" 2>&1 || { cat "$work/build.log"; exit 2; }
probe=$PWD/zig-out/bin/zer0-os-probe
inject=$work/inject

wait_socket() { # wait_socket NAME
    for _ in $(seq 50); do [ -S "$XDG_RUNTIME_DIR/$1" ] && return 0; sleep 0.1; done
    return 1
}

# libwayland 1.24 writes object ids as wl_surface#3; older ones wl_surface@3.
normalize_log() { sed -i -E 's/([a-z0-9_]+)#([0-9]+)/\1@\2/g' "$1"; }

# probe OUT MS [args...]: run the probe in the foreground, protocol log in OUT.wl.
probe() {
    local out=$1 ms=$2
    shift 2
    WAYLAND_DEBUG=client timeout 20 "$probe" --backend wayland --ms "$ms" "$@" >"$out" 2>"$out.wl"
    echo "exit $?" >>"$out"
    normalize_log "$out.wl"
}
# probe_bg OUT MS [args...]: the same in the background; finish_bg waits.
probe_bg() {
    local out=$1 ms=$2
    shift 2
    (WAYLAND_DEBUG=client timeout 20 "$probe" --backend wayland --ms "$ms" "$@" >"$out" 2>"$out.wl"; echo "exit $?" >>"$out") &
    bg_pid=$! bg_out=$out
}
finish_bg() { wait "$bg_pid"; normalize_log "$bg_out.wl"; }

# The wl_surface of the frame's top part: the first subsurface created.
top_surface() { grep -m1 -oE 'get_subsurface\(new id wl_subsurface@[0-9]+, wl_surface@[0-9]+' "$1" | grep -oE 'wl_surface@[0-9]+$'; }

# bar_run PNG RGBHEX MIN: a row of the screenshot holds a run of at least MIN
# pixels of exactly that colour (the title bar), and some pixels in the
# band below it differ (title text or button glyphs).
bar_run() {
    python3 -I - "$@" <<'EOF'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
want = tuple(int(sys.argv[2][i:i + 2], 16) for i in (0, 2, 4))
need = int(sys.argv[3])
w, h = im.size
px = im.load()
for y in range(h):
    run = best = 0
    end = 0
    for x in range(w):
        run = run + 1 if px[x, y] == want else 0
        if run > best:
            best, end = run, x
    if best >= need:
        x0 = end - best + 1
        marks = sum(1 for yy in range(max(0, y - 30), min(h, y + 30)) for x in range(x0, end + 1)
                    if abs(px[x, yy][0] - want[0]) > 60)
        sys.exit(0 if marks > 40 else 1)
sys.exit(1)
EOF
}

# ---- 1. weston: the fallback frame engages ----------------------------------

weston --backend=headless --renderer=pixman --socket=zer0-csd-w1 --debug \
    --width=800 --height=600 >"$work/weston1.log" 2>&1 &
pids+=($!)
wait_socket zer0-csd-w1 || { echo "weston did not start"; cat "$work/weston1.log"; exit 2; }
export WAYLAND_DISPLAY=zer0-csd-w1

f=$work/w_map.txt
ZER0_THEME=light probe_bg "$f" 2500 --vulkan --title "zer0 — Café Größe"
sleep 1.3
(cd "$work" && timeout 5 weston-screenshooter >/dev/null 2>&1)
finish_bg
shot=$(ls "$work"/wayland-screenshot-*.png 2>/dev/null | head -1)
check "weston: frame drawn, application not asked to draw chrome" "$f" '^event decorations false' 'client_decorated false'
check "weston: four frame subsurfaces on the content surface" "$f.wl" \
    'get_subsurface\(new id wl_subsurface@[0-9]+, wl_surface@[0-9]+, wl_surface@3\)'
[ "$(grep -c 'get_subsurface(' "$f.wl")" -eq 4 ] && pass "weston: exactly four subsurfaces" || fail "weston: exactly four subsurfaces"
check "weston: parts placed around a 480x320 content" "$f.wl" \
    'set_position\(-9, -45\)' 'set_position\(-9, 0\)' 'set_position\(480, 0\)' 'set_position\(-9, 320\)'
check "weston: window geometry covers bar and border, not the margin" "$f.wl" 'set_window_geometry\(-1, -37, 482, 358\)'
check "weston: application sees the content size" "$f" '^event resized 480x320 px 480x320 scale 1.00' 'state 480x320 pixels 480x320'
check "weston: frame buffers sized to their parts" "$f.wl" \
    'create_buffer\(new id wl_buffer@[0-9]+, 0, 498, 45, 1992, 0\)' 'create_buffer\(new id wl_buffer@[0-9]+, 0, 9, 320, 36, 0\)' \
    'create_buffer\(new id wl_buffer@[0-9]+, 0, 498, 9, 1992, 0\)'
n=$(grep -c '^event frame' "$f")
[ "$n" -ge 20 ] && pass "weston: Vulkan presents under the frame ($n frames)" || fail "weston: Vulkan presents under the frame ($n frames)"
check "weston: probe exits cleanly" "$f" '^exit 0$'
if [ -n "$shot" ] && bar_run "$shot" fafafa 300; then
    pass "weston: screenshot shows the light title bar with marks"
    cp "$shot" "$work/frame-light.png"
else fail "weston: screenshot shows the light title bar with marks"; fi

f=$work/w_max.txt
probe "$f" 900 --vulkan --mode maximized
cfg=$(grep -m1 -oE 'xdg_toplevel@[0-9]+\.configure\([0-9]+, [0-9]+' "$f.wl" | grep -oE '[0-9]+, [0-9]+$')
cw=${cfg%%,*}
ch=${cfg##* }
check "weston maximized: content = configure minus the 36-point bar" "$f" "^event resized ${cw}x$((ch - 36)) "
check "weston maximized: geometry is bar plus content" "$f.wl" "set_window_geometry\(0, -36, $cw, $ch\)" 'set_position\(0, -36\)'
[ "$(grep -c 'set_position(' "$f.wl")" -eq 1 ] && pass "weston maximized: only the title bar is shown" || fail "weston maximized: only the title bar is shown"

f=$work/w_full.txt
probe "$f" 900 --vulkan --mode fullscreen
check "weston fullscreen: content fills the output, no frame" "$f" '^event resized 800x600 ' 'client_decorated false'
check "weston fullscreen: geometry is the content" "$f.wl" 'set_window_geometry\(0, 0, 800, 600\)'
absent "weston fullscreen: no frame part placed" "$f.wl" 'wl_subsurface@[0-9]+\.set_position'

f=$work/w_tofull.txt
probe "$f" 1200 --vulkan --set-mode fullscreen
[ "$(grep -c 'attach(nil, 0, 0)' "$f.wl")" -ge 4 ] && pass "weston: going fullscreen hides all four parts" || fail "weston: going fullscreen hides all four parts"
check "weston: going fullscreen reports the full output" "$f" '^event mode fullscreen' '^event resized 800x600 '

f=$work/w_title.txt
probe "$f" 900 --vulkan --set-title "Renamed ✓"
top=$(top_surface "$f.wl")
if [ -n "$top" ] && awk -v s="$top.attach" '/set_title\("Renamed/ { on = 1 } on && index($0, s) { found = 1 } END { exit !found }' "$f.wl"; then
    pass "weston: a new title re-renders the title bar"
else fail "weston: a new title re-renders the title bar"; fi

f=$work/w_deco.txt
probe "$f" 900 --vulkan --set-decorations none
check "weston: Decorations.none at runtime removes the frame" "$f" '^event decorations false' '^event decorations true' 'client_decorated true'
[ "$(grep -c 'wl_subsurface@[0-9]*\.destroy' "$f.wl")" -eq 4 ] && pass "weston: all subsurfaces destroyed" || fail "weston: all subsurfaces destroyed"
check "weston: geometry falls back to the content" "$f.wl" 'set_window_geometry\(0, 0, 480, 320\)'

f=$work/w_none.txt
probe "$f" 600 --vulkan --no-decorations
check "weston: undecorated window stays frameless" "$f" '^event decorations true' 'client_decorated true'
absent "weston: no subsurfaces for an undecorated window" "$f.wl" 'get_subsurface'

# ---- 1b. weston at 2x, dark theme ---------------------------------------------

weston --backend=headless --renderer=pixman --socket=zer0-csd-w2 --debug --scale=2 \
    --width=1000 --height=700 >"$work/weston2.log" 2>&1 &
pids+=($!)
wait_socket zer0-csd-w2 || { echo "weston (2x) did not start"; exit 2; }
export WAYLAND_DISPLAY=zer0-csd-w2
rm -f "$work"/wayland-screenshot-*.png
f=$work/w_2x.txt
ZER0_THEME=dark probe_bg "$f" 2500 --vulkan --title "zer0 at 2x — dark"
sleep 1.3
(cd "$work" && timeout 5 weston-screenshooter >/dev/null 2>&1)
finish_bg
shot=$(ls "$work"/wayland-screenshot-*.png 2>/dev/null | head -1)
check "weston 2x: content reported at scale 2" "$f" '^event resized 480x320 px 960x640 scale 2.00'
check "weston 2x: frame rendered at device resolution" "$f.wl" \
    'create_buffer\(new id wl_buffer@[0-9]+, 0, 996, 90, 3984, 0\)' 'set_destination\(498, 45\)' 'create_buffer\(new id wl_buffer@[0-9]+, 0, 18, 640, 72, 0\)'
if [ -n "$shot" ] && bar_run "$shot" 242424 700; then
    pass "weston 2x: screenshot shows the dark title bar with marks"
    cp "$shot" "$work/frame-dark-2x.png"
else fail "weston 2x: screenshot shows the dark title bar with marks"; fi

# ---- 2. sway: server-side decorations, nothing changes ----------------------------

start_sway() { # start_sway CONFIG-LINES
    printf 'output HEADLESS-1 resolution 1280x800\nseat seat0 fallback true\n%s\n' "$1" >"$work/sway.conf"
    # sway would reuse an inherited SWAYSOCK as its own socket path.
    env -u SWAYSOCK WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman \
        sway -c "$work/sway.conf" >"$work/sway.log" 2>&1 &
    sway_pid=$!
    pids+=($sway_pid)
    for _ in $(seq 50); do
        sock=$(ls "$XDG_RUNTIME_DIR"/wayland-[0-9] 2>/dev/null | head -1)
        ipc=$(ls "$XDG_RUNTIME_DIR"/sway-ipc.*.sock 2>/dev/null | head -1)
        [ -n "$sock" ] && [ -n "$ipc" ] && break
        sleep 0.1
    done
    [ -n "${sock:-}" ] || { echo "sway did not start"; cat "$work/sway.log"; exit 2; }
    export WAYLAND_DISPLAY=$(basename "$sock") SWAYSOCK=$ipc
}
stop_sway() { kill "$sway_pid" 2>/dev/null; wait "$sway_pid" 2>/dev/null; rm -f "$XDG_RUNTIME_DIR"/wayland-[0-9]* "$XDG_RUNTIME_DIR"/sway-ipc.*; }

start_sway ""
f=$work/s_ssd.txt
probe "$f" 1000 --vulkan
check "sway: server-side decorations granted" "$f" '^event decorations false' 'client_decorated false' '^event resized 480x320 '
absent "sway: no frame subsurfaces" "$f.wl" 'get_subsurface'
absent "sway: window geometry never set" "$f.wl" 'set_window_geometry'
stop_sway

if [ "$quick" -eq 0 ]; then
    if env -u SWAYSOCK -u WAYLAND_DISPLAY bash scripts/verify_os_wayland.sh >"$work/wayland_suite.log" 2>&1; then
        pass "sway: scripts/verify_os_wayland.sh passes ($(grep -c '^PASS' "$work/wayland_suite.log") checks)"
    else
        fail "sway: scripts/verify_os_wayland.sh passes"
        grep '^FAIL' "$work/wayland_suite.log"
    fi
fi

# ---- 3. sway with client-side decorations: pointer on the frame -----------------

start_sway 'for_window [app_id="dev.zer0.probe"] floating enable, border csd'

# Screen position of the content's (0, 0), from sway's window rectangle
# (the window geometry, which starts 1 point left of and 37 above the content).
origin() {
    swaymsg -t get_tree | python3 -I -c '
import json, sys
def walk(n):
    if n.get("app_id") == "dev.zer0.probe":
        r = n["rect"]
        print(r["x"] + 1, r["y"] + 37, r["width"] - 2, r["height"] - 38)
        sys.exit(0)
    for c in n.get("nodes", []) + n.get("floating_nodes", []):
        walk(c)
walk(json.load(sys.stdin))'
}
at() { echo "$((ox + $1)) $((oy + $2))"; } # content point -> screen point

f=$work/c_edges.txt
probe_bg "$f" 7000 --vulkan --title "zer0 CSD on sway"
sleep 1.2
read -r ox oy cw ch <<<"$(origin)"
"$inject" pointer \
    move $(at 200 -18) move $(at $((cw - 51)) -18) \
    move $(at 200 -37) click move $(at 200 "$ch") click \
    move $(at -1 120) click move $(at "$cw" 120) click \
    move $(at -1 -37) click move $(at "$cw" -37) click \
    move $(at -1 "$ch") click move $(at "$cw" "$ch") click \
    move $(at 10 -37) click move $(at -1 -20) click \
    move $(at 150 100) click \
    move $(at 200 -18) right move $(at 200 -18) click \
    move $(at $((cw - 83)) -18) click \
    move $(at $((cw - 19)) -18) click >"$work/inject.log" 2>&1
finish_bg
check "sway csd: frame engaged with a seat" "$f" '^event decorations false' '^event focus true'
edges=$(grep -oE 'xdg_toplevel@[0-9]+\.resize\(wl_seat@[0-9]+, [0-9]+, [0-9]+' "$f.wl" | grep -oE '[0-9]+$' | tr '\n' ' ')
[ "$edges" = "1 2 4 8 5 9 6 10 5 5 " ] && pass "sway csd: all 8 resize edges, corners enlarged ($edges)" || fail "sway csd: all 8 resize edges, corners enlarged (got: $edges)"
shapes=$(grep -oE 'set_shape\([0-9]+, [0-9]+' "$f.wl" | grep -oE '[0-9]+$' | sort -un | tr '\n' ' ')
[ "$shapes" = "1 18 19 20 21 22 23 24 25 " ] && pass "sway csd: edge cursors n s e w ne nw se sw ($shapes)" || fail "sway csd: edge cursors (got: $shapes)"
top=$(top_surface "$f.wl")
check "sway csd: hovering a button re-renders the title bar" "$f.wl" "$top\.attach\(wl_buffer"
[ "$(grep -c "$top\.attach(wl_buffer" "$f.wl")" -ge 3 ] && pass "sway csd: hover in and out redraws" || fail "sway csd: hover in and out redraws"
check "sway csd: content click arrives in content coordinates only" "$f" '^event pointer_enter 150\.0,100\.0' '^event pointer_button left down clicks 1 at 150\.0,100\.0'
[ "$(grep -c '^event pointer_button' "$f")" -eq 2 ] && pass "sway csd: frame clicks never reach the application" || fail "sway csd: frame clicks never reach the application"
absent "sway csd: no pointer events with frame coordinates" "$f" '^event pointer_(enter|motion) -'
check "sway csd: right click opens the window menu at the pointer" "$f.wl" 'show_window_menu\(wl_seat@[0-9]+, [0-9]+, 200, -18\)'
check "sway csd: pressing the bar starts a move" "$f.wl" 'xdg_toplevel@[0-9]+\.move\(wl_seat@[0-9]+, [0-9]+\)'
check "sway csd: minimize button" "$f.wl" 'xdg_toplevel@[0-9]+\.set_minimized\(\)'
check "sway csd: close button asks the application to close" "$f" '^event close_requested' '^exit 0$'

f=$work/c_max.txt
probe_bg "$f" 3000 --vulkan
sleep 1.2
read -r ox oy cw ch <<<"$(origin)"
"$inject" pointer move $(at 200 -18) dclick move $(at $((cw - 51)) -18) click >"$work/inject2.log" 2>&1
finish_bg
[ "$(grep -cE '(un)?set_maximized\(\)' "$f.wl")" -ge 2 ] && pass "sway csd: double click and maximize button toggle maximize" || fail "sway csd: double click and maximize button toggle maximize"
stop_sway

leaky=$(grep -l "leaked" "$work"/*.txt "$work"/*.txt.wl 2>/dev/null | xargs -r -n1 basename | tr '\n' ' ')
[ -z "$leaky" ] && pass "no leaks in any probe run" || fail "no leaks in any probe run ($leaky)"

if [ -n "${ZER0_CSD_SHOTS:-}" ]; then
    mkdir -p "$ZER0_CSD_SHOTS" && cp "$work"/frame-*.png "$ZER0_CSD_SHOTS"/ 2>/dev/null
fi

echo
if [ "$fails" -eq 0 ]; then echo "all frame checks passed"; else echo "$fails frame check(s) failed"; fi
exit $((fails > 0))
