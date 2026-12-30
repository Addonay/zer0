#!/usr/bin/env bash
# End-to-end checks of the zer0.os Wayland backend against headless sway.
# Prints PASS/FAIL per check and exits non-zero when any check fails.
#
# Needs: sway, swaymsg, wtype, wl-copy, wl-paste and a Vulkan driver with
# Wayland WSI (Mesa lavapipe works). The probe presents through Vulkan so
# sway maps, focuses and routes input to its window. Pointer, input-method
# and drag-and-drop input comes from scripts/wayland_inject.zig, which is
# built on zer0's own Wayland wire layer.
set -u
cd "$(dirname "$0")/.."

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

for tool in sway swaymsg wtype wl-copy wl-paste; do
    command -v "$tool" >/dev/null || { echo "missing tool: $tool"; exit 2; }
done

work=$(mktemp -d /tmp/zer0-verify-wayland.XXXXXX)
export XDG_RUNTIME_DIR="$work/run"
mkdir -m 700 "$XDG_RUNTIME_DIR"
export LANG=C.UTF-8
unset WAYLAND_DISPLAY DISPLAY SWAYSOCK
export DBUS_SESSION_BUS_ADDRESS="unix:path=$work/no-bus" # not the real desktop's
sway_pid=
cleanup() {
    [ -n "$sway_pid" ] && kill "$sway_pid" 2>/dev/null && wait "$sway_pid" 2>/dev/null
    rm -rf "$work"
}
trap cleanup EXIT

echo "building probe and injector..."
zig build install >"$work/build.log" 2>&1 || { cat "$work/build.log"; exit 2; }
zig build-exe -lc --dep wl -Mroot=scripts/wayland_inject.zig -Mwl=src/os/linux/wl_proto.zig \
    -femit-bin="$work/inject" >>"$work/build.log" 2>&1 || { cat "$work/build.log"; exit 2; }
probe=./zig-out/bin/zer0-os-probe
inject=$work/inject

# A fixed border: a title bar is as tall as whatever font sway finds.
printf 'output HEADLESS-1 resolution 1280x800\nseat seat0 fallback true\ndefault_border pixel 2\n' >"$work/sway.conf"
WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman \
    sway -c "$work/sway.conf" >"$work/sway.log" 2>&1 &
sway_pid=$!
for _ in $(seq 50); do
    sock=$(ls "$XDG_RUNTIME_DIR"/wayland-[0-9] 2>/dev/null | head -1)
    ipc=$(ls "$XDG_RUNTIME_DIR"/sway-ipc.*.sock 2>/dev/null | head -1)
    [ -n "$sock" ] && [ -n "$ipc" ] && break
    sleep 0.1
done
[ -n "${sock:-}" ] || { echo "sway did not start"; cat "$work/sway.log"; exit 2; }
export WAYLAND_DISPLAY=$(basename "$sock") SWAYSOCK="$ipc"

# run_probe OUT MS [probe args...]: start the probe in the background.
run_probe() {
    local out=$1 ms=$2
    shift 2
    "$probe" --backend wayland --ms "$ms" "$@" >"$out" 2>"$out.err" &
    probe_pid=$!
    sleep 0.7
}
finish_probe() { wait "$probe_pid"; echo "exit $?" >>"$1"; }

# 1. Mapping, first events, displays, Vulkan presentation, clean exit.
f=$work/map.txt
run_probe "$f" 1500 --vulkan
finish_probe "$f"
check "window maps: resized, visible, frame, focus" "$f" \
    '^event resized 480x320 px 480x320 scale 1.00' '^event visible true' '^event frame' '^event focus true'
check "displays listed (HEADLESS-1, primary)" "$f" '^display [0-9]+ HEADLESS-1 1280x800@.* scale 1.00 primary true'
check "window reports its display" "$f" '^event window_display [0-9]+'
check "server-side decorations granted" "$f" '^event decorations false' 'client_decorated false'
if [ "$(grep -c '^event frame' "$f")" -ge 20 ]; then pass "Vulkan presents and frame callbacks pace it ($(grep -c '^event frame' "$f") frames)"; else fail "Vulkan presentation / frame callbacks"; fi
check "probe exits cleanly" "$f" '^exit 0$'

f=$work/nodeco.txt
"$probe" --backend wayland --ms 300 --no-decorations >"$f" 2>&1
check "undecorated window draws its own frame" "$f" '^event decorations true' 'client_decorated true'

# 2. Keyboard: keys, text (non-ASCII), repeat.
f=$work/keys.txt
run_probe "$f" 3000 --vulkan
# Every wtype run plugs in a new virtual keyboard; give the client a moment to
# bind it before the first key.
wtype -s 300 'hé'
sleep 0.2
wtype -s 300 -P a -s 800 -p a
finish_probe "$f"
check "keys and text, including non-ASCII" "$f" '^event key key_h .* down' '^event text "h"' '^event text "é"' '^event key key_h .* up'
check "client-side key repeat" "$f" '^event key key_a .* down repeat' 'event key key_a .* up'

# 3. Pointer: enter, motion, click counts, buttons, wheel and touchpad scroll.
f=$work/pointer.txt
run_probe "$f" 3500 --vulkan
"$inject" pointer move 300 300 move 320 310 click dclick right wheel 1 finger 12.5
finish_probe "$f"
check "pointer enter and motion" "$f" '^event pointer_enter' '^event pointer_motion 318.0,308.0'
check "click counts 1, 2, 3" "$f" 'left down clicks 1 ' 'left down clicks 2 ' 'left down clicks 3 '
check "right button" "$f" '^event pointer_button right down'
check "wheel notch: steps and pixels" "$f" '^event scroll dx 0.00 dy 15.00 steps 0.00,1.00 wheel update'
check "touchpad scroll ends with stop" "$f" 'dy 12.50 .* finger update' 'finger stop'

# 4. Fractional scale and fullscreen.
f=$work/scale.txt
run_probe "$f" 3500 --vulkan
swaymsg output HEADLESS-1 scale 1.5 >/dev/null
sleep 0.6
swaymsg fullscreen enable >/dev/null
sleep 0.5
swaymsg fullscreen disable >/dev/null
sleep 0.4
swaymsg output HEADLESS-1 scale 1 >/dev/null
finish_probe "$f"
check "fractional scale 1.5 reported" "$f" 'scale 1.50' '^event display_changed'
if awk '/^event resized/ && / scale 1.50/ { split($3, l, "x"); split($5, p, "x");
        if (int(l[1] * 1.5 + 0.5) != p[1] || int(l[2] * 1.5 + 0.5) != p[2]) bad = 1; n++ }
        END { exit !(n > 0 && !bad) }' "$f"; then pass "pixel size = round(logical x 1.5)"; else fail "pixel size = round(logical x 1.5)"; fi
check "fullscreen mode changes" "$f" '^event mode fullscreen' '^event mode normal' 'px 1280x800 scale 1.50'

# 4b. A window opened on a 1.5 output starts at 1.5 and is laid out once
# per size: no report at a guessed or rounded scale, none repeated.
f=$work/scale-start.txt
swaymsg output HEADLESS-1 scale 1.5 >/dev/null
sleep 0.3
run_probe "$f" 1200 --vulkan
finish_probe "$f"
swaymsg output HEADLESS-1 scale 1 >/dev/null
sleep 0.3
if awk '/^event resized/ { n++; if ($0 !~ / scale 1.50$/) bad = 1; if ($0 == last) bad = 1; last = $0 }
        END { exit !(n > 0 && !bad) }' "$f"; then
    pass "opened at 1.5: every size reported at 1.50, none twice"
else
    fail "opened at 1.5: every size reported at 1.50, none twice ($(grep -c '^event resized' "$f") resizes)"
fi

# 5. Clipboard and primary selection, both directions.
printf 'copied by wl-copy ✓' | wl-copy 2>/dev/null
printf 'primary from wl-copy' | wl-copy --primary 2>/dev/null
sleep 0.3
f=$work/clipget.txt
"$probe" --backend wayland --vulkan --ms 1500 --clip-get >"$f" 2>&1
check "read clipboard from another client" "$f" '^event clipboard_data text/plain;charset=utf-8 "copied by wl-copy ✓"'
f=$work/primget.txt
"$probe" --backend wayland --vulkan --ms 1500 --clip-get --primary >"$f" 2>&1
check "read primary selection from another client" "$f" '^event clipboard_data text/plain;charset=utf-8 "primary from wl-copy"'

f=$work/clipset.txt
run_probe "$f" 3000 --vulkan --clip-set "zer0 owns this ✓"
"$inject" pointer move 400 400 click
got=$(timeout 3 wl-paste 2>/dev/null)
types=$(timeout 3 wl-paste --list-types 2>/dev/null | tr '\n' ' ')
printf 'taken over' | wl-copy 2>/dev/null
finish_probe "$f"
if [ "$got" = "zer0 owns this ✓" ]; then pass "another client reads our clipboard"; else fail "another client reads our clipboard (got '$got')"; fi
case "$types" in *"text/plain;charset=utf-8 text/plain UTF8_STRING STRING TEXT"*) pass "offered MIME types";; *) fail "offered MIME types ($types)";; esac
check "clipboard_changed when another client takes over" "$f" '^event clipboard_changed clipboard'

f=$work/primset.txt
run_probe "$f" 2500 --vulkan --primary --clip-set "zer0 primary"
"$inject" pointer move 400 400 click
got=$(timeout 3 wl-paste --primary 2>/dev/null)
finish_probe "$f"
if [ "$got" = "zer0 primary" ]; then pass "another client reads our primary selection"; else fail "another client reads our primary selection (got '$got')"; fi

# Larger than a pipe buffer both ways: our side streams across pumps.
big=$(head -c 120000 /dev/zero | tr '\0' x)
f=$work/bigset.txt
run_probe "$f" 2500 --vulkan --clip-set "$big"
"$inject" pointer move 400 400 click
n=$(timeout 3 wl-paste -n 2>/dev/null | wc -c)
finish_probe "$f"
if [ "$n" -eq 120000 ]; then pass "serve a 120 KB selection"; else fail "serve a 120 KB selection (got $n bytes)"; fi
head -c 1500000 /dev/urandom | base64 -w0 | head -c 2000000 | wl-copy 2>/dev/null
f=$work/bigget.txt
"$probe" --backend wayland --vulkan --ms 2500 --clip-get >"$f" 2>&1
n=$(awk '/^event clipboard_data/ { print length($0) - 48 }' "$f" | sort -n | tail -1)
if [ "${n:-0}" -eq 2000000 ]; then pass "read a 2 MB selection"; else fail "read a 2 MB selection (got ${n:-0} bytes)"; fi

# An owner that never answers: null after 2 s, frames keep flowing meanwhile.
"$inject" stall 6000 >"$work/stall.log" 2>&1 &
stall_pid=$!
sleep 2
f=$work/stall.txt
"$probe" --backend wayland --vulkan --ms 3500 --clip-get >"$f" 2>&1
frames=$(awk '/clipboard_changed clipboard/ { on = 1; next } on && /^event frame/ { n++ } on && /^event clipboard_data/ { print n + 0; exit }' "$f")
wait "$stall_pid"
if grep -q '^event clipboard_data text/plain;charset=utf-8 (none)' "$f" && [ "${frames:-0}" -ge 90 ]; then
    pass "stalled owner: null after the timeout, loop never blocked ($frames frames)"
else fail "stalled owner: null after the timeout, loop never blocked (${frames:-0} frames)"; fi

# 6. Input method: preedit then commit through text-input-v3.
f=$work/ime.txt
run_probe "$f" 3000 --vulkan --text-input
"$inject" ime "にほ" "日本" >"$work/ime.log" 2>&1
finish_probe "$f"
check "IME preedit, end of preedit, commit" "$f" '^event preedit "にほ"' '^event preedit ""' '^event text "日本"'

# 7. Pointer lock with relative motion.
f=$work/lock.txt
run_probe "$f" 2500 --vulkan --lock locked
"$inject" pointer move 300 300 rel 10 5 rel -3 4
finish_probe "$f"
check "pointer lock and relative motion" "$f" '^lock locked true' '^event relative_motion 10.0,5.0' '^event relative_motion -3.0,4.0'

# 8. Drag and drop of a file URI.
f=$work/dnd.txt
run_probe "$f" 4000 --vulkan
"$inject" drag "file:///tmp/My%20File.txt" 300 400 >"$work/dnd.log" 2>&1
finish_probe "$f"
check "drag enter, motion and drop with a decoded path" "$f" '^event drop enter' '^event drop motion' '^event drop drop .* path:/tmp/My File.txt'

# 9. Output hotplug.
f=$work/hotplug.txt
run_probe "$f" 2500 --vulkan
swaymsg create_output >/dev/null
sleep 0.5
new=$(swaymsg -t get_outputs | grep -o '"HEADLESS-[0-9]*"' | tail -1 | tr -d '"')
swaymsg move workspace to output "$new" >/dev/null
sleep 0.5
swaymsg output "$new" unplug >/dev/null
finish_probe "$f"
check "display added, window moves, display removed" "$f" '^event display_added' '^event resized 1916x1076' '^event display_removed' '^exit 0$'

# 10. Icon, pointer image, hiding and showing. WAYLAND_DEBUG shows the requests.
f=$work/icon.txt
WAYLAND_DEBUG=1 run_probe "$f" 2000 --vulkan --icon --cursor-image
"$inject" pointer move 300 300 move 320 310
finish_probe "$f"
if grep -q 'xdg_toplevel_icon_manager_v1' "$f.err"; then
    check "window icon: square buffers for both sizes" "$f.err" 'xdg_toplevel_icon_v1[#@][0-9]+\.add_buffer' 'create_buffer\(new id wl_buffer[#@][0-9]+, 0, 32, 32, 128, 0\)' 'set_icon\(xdg_toplevel[#@][0-9]+, xdg_toplevel_icon_v1'
else pass "window icon: compositor has no xdg-toplevel-icon"; fi
check "custom pointer image with its hot spot" "$f.err" 'create_buffer\(new id wl_buffer[#@][0-9]+, 0, 16, 16, 64, 0\)' 'set_cursor\([0-9]+, wl_surface[#@][0-9]+, 3, 5\)'

f=$work/hide.txt
run_probe "$f" 2500 --vulkan --hide-show --set-mode fullscreen
during=$(swaymsg -t get_tree | grep -c 'zer0 os probe')
sleep 0.6
after=$(swaymsg -t get_tree | grep -c 'zer0 os probe')
finish_probe "$f"
if [ "$during" -eq 0 ] && [ "$after" -gt 0 ]; then pass "setVisible(false) takes the window away, true brings it back"; else fail "setVisible (hidden: $during windows, shown: $after)"; fi
awk '/^event visible false/ { on = 1 } on' "$f" >"$work/shown.txt"
check "a shown window draws again and keeps its mode" "$work/shown.txt" '^event visible true' '^event frame' '^event focus true' 'state 1280x800' '^exit 0$'
f=$work/hidden.txt
"$probe" --backend wayland --ms 1200 --vulkan --hidden >"$f" 2>&1
check "a window created hidden appears later" "$f" '^event visible true' '^event frame'

# 11. Dragging out, to another zer0 window and inside the same one.
f=$work/dragout.txt
run_probe "$f" 4500 --vulkan --drag-source --title "drag from"
from_pid=$probe_pid
g=$work/dragto.txt
run_probe "$g" 3800 --vulkan --title "drag to"
"$inject" pointer move 300 300 down move 400 310 move 900 320 move 910 330 up
wait "$from_pid"; echo "exit $?" >>"$f"
finish_probe "$g"
check "drag out to another window: types, then the file" "$g" '^event drop enter .* text/uri-list' '^event drop drop 26[0-9].* path:/tmp/zer0 drag.txt as text/uri-list 29 bytes action copy'
check "drag out: finished with the action, provider released" "$f" '^event drag_finished copy' '^release'
f=$work/dragself.txt
WAYLAND_DEBUG=1 run_probe "$f" 2500 --vulkan --drag-source --drag-move --drop-custom --drop-action move
"$inject" pointer move 300 300 down move 400 310 move 410 320 up
finish_probe "$f"
check "drag inside the window: own type, made on request, moved" "$f" '^provide application/x-zer0' '^event drop drop 408.0,318.0 as application/x-zer0 23 bytes action move' '^event drag_finished move'
check "drag image follows the pointer" "$f.err" 'wl_surface[#@][0-9]+\.offset\(-4, -4\)' 'start_drag\(wl_data_source[#@][0-9]+, wl_surface[#@][0-9]+, wl_surface'
f=$work/dragno.txt
run_probe "$f" 2500 --vulkan --drag-source --drop-action none
"$inject" pointer move 300 300 down move 400 310 move 410 320 up
finish_probe "$f"
check "refused drop: finished with none" "$f" '^event drag_finished none' '^release'
f=$work/lazy.txt
run_probe "$f" 2500 --vulkan --clip-lazy
"$inject" pointer move 400 400 click
got=$(timeout 3 wl-paste -n 2>/dev/null)
got2=$(timeout 3 wl-paste -n -t application/x-zer0 2>/dev/null)
printf 'other' | wl-copy 2>/dev/null
finish_probe "$f"
if [ "$got/$got2" = "made text/plain;charset=utf-8/made application/x-zer0" ] && [ "$(grep -c '^provide' "$f")" -eq 2 ] && grep -q '^release' "$f"; then pass "lazy clipboard: made once per type, released when replaced"; else fail "lazy clipboard (got '$got' '$got2')"; fi

leaky=$(grep -l "leaked" "$work"/*.txt "$work"/*.err 2>/dev/null | xargs -r -n1 basename | tr '\n' ' ')
if [ -z "$leaky" ]; then pass "no leaks in any probe run"; else fail "no leaks in any probe run ($leaky)"; fi

echo
if [ "$fails" -eq 0 ]; then echo "all Wayland checks passed"; else echo "$fails Wayland check(s) failed"; fi
exit $((fails > 0))
