#!/usr/bin/env bash
# End-to-end checks for the zer0.os X11 backend on a private Xvfb.
# Prints PASS/FAIL per check and exits non-zero when any check fails.
#   scripts/verify_os_x11.sh            (uses display :91, or $ZER0_X11_DISPLAY)
set -u
cd "$(dirname "$0")/.."
DPY="${ZER0_X11_DISPLAY:-:91}"
TMP="$(mktemp -d)"
FAILS=0
XVFB_PID=""

cleanup() {
    pkill -f "zer0-os-probe --backend x11" 2>/dev/null
    [ -n "$XVFB_PID" ] && kill "$XVFB_PID" 2>/dev/null
    rm -rf "$TMP"
}
trap cleanup EXIT

check() { # name, command...
    local name="$1"; shift
    if "$@" >"$TMP/check.out" 2>&1; then echo "PASS $name"; else echo "FAIL $name"; sed 's/^/    /' "$TMP/check.out" | head -20; FAILS=$((FAILS + 1)); fi
}
has() { grep -qF -- "$2" "$1" || { echo "missing: $2"; echo "--- $1:"; head -40 "$1"; return 1; }; }
lacks() { ! grep -qF -- "$2" "$1" || { echo "unexpected: $2"; return 1; }; }

echo "building probe and helper client"
zig build install >"$TMP/build.log" 2>&1 || { cat "$TMP/build.log"; exit 1; }
gcc -O1 -o "$TMP/client" scripts/verify_os_x11_client.c -lX11 -lXfixes -lXext || exit 1
PROBE=./zig-out/bin/zer0-os-probe
CLIENT="$TMP/client"

Xvfb "$DPY" -screen 0 1280x800x24 -noreset -nolisten tcp >"$TMP/xvfb.log" 2>&1 &
XVFB_PID=$!
export DISPLAY="$DPY" LC_ALL=C.UTF-8
export DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent/zer0-no-bus # not the real desktop's
for _ in $(seq 100); do xdotool getdisplaygeometry >/dev/null 2>&1 && break; sleep 0.1; done
xrdb -load /dev/null
# Xvfb starts with its CRTC unconfigured; configure it so RandR reports a monitor.
xrandr --output screen --auto

# probe LOG MS ARGS...: start the probe in the background and wait for its window.
probe() {
    local log="$1" ms="$2"; shift 2
    "$PROBE" --backend x11 --ms "$ms" "$@" >"$log" 2>&1 &
    WIN=$(xdotool search --sync --name 'zer0 os probe' 2>/dev/null | head -1)
}
finish() { wait "$(pgrep -n -f 'zer0-os-probe --backend x11')" 2>/dev/null; sleep 0.2; }

# ---- window basics -----------------------------------------------------------
probe "$TMP/map.log" 1200
xprop -id "$WIN" WM_CLASS _NET_WM_NAME _NET_WM_PID WM_PROTOCOLS XdndAware WM_HINTS >"$TMP/props.txt"
"$CLIENT" ping "$WIN" >"$TMP/ping.txt"
finish
check "window maps: resized, visible, frame" bash -c "grep -q 'event resized 480x320 px 480x320 scale 1.00' $TMP/map.log && grep -q 'event visible true' $TMP/map.log && grep -q 'event frame' $TMP/map.log && grep -q 'event window_display 1' $TMP/map.log"
check "ICCCM/EWMH properties" bash -c "grep -q 'WM_CLASS(STRING) = \"dev.zer0.probe\", \"dev.zer0.probe\"' $TMP/props.txt && grep -q '_NET_WM_NAME(UTF8_STRING) = \"zer0 os probe\"' $TMP/props.txt && grep -q '_NET_WM_PID(CARDINAL)' $TMP/props.txt && grep -q 'WM_DELETE_WINDOW, _NET_WM_PING' $TMP/props.txt && grep -q 'XdndAware' $TMP/props.txt && grep -q 'accepts input or input focus: True' $TMP/props.txt"
check "_NET_WM_PING answered on the root window" has "$TMP/ping.txt" "pong window=root stamp=4242"

probe "$TMP/icon.log" 1200 --icon --cursor-image
xprop -id "$WIN" -f _NET_WM_ICON 32c _NET_WM_ICON >"$TMP/icon.txt"
xdotool mousemove --window "$WIN" 100 100; sleep 0.2
"$CLIENT" cursor "$WIN" >"$TMP/cursor.txt"
finish
check "window icon: both sizes, straight ARGB" bash -c "grep -Eq '^_NET_WM_ICON\(CARDINAL\) = 16, 16, (4294901760|-65536), ' $TMP/icon.txt && grep -Eq '(4294901760|-65536), 32, 16, (4294901760|-65536)' $TMP/icon.txt"
check "custom pointer image with its hot spot" has "$TMP/cursor.txt" "cursor 16x16 hot 3,5 pixel ffff0000"

probe "$TMP/hide.log" 1400 --hide-show
finish
check "setVisible hides and shows the window again" bash -c "grep '^event visible' $TMP/hide.log | tr '\n' ' ' | grep -q 'visible true event visible false event visible true'"

probe "$TMP/shape.log" 2600 --frames --transparent --blur --radius 12
sleep 0.3
"$CLIENT" shape "$WIN" >"$TMP/shape.txt"
"$CLIENT" compositor 700 &
sleep 0.4
"$CLIENT" shape "$WIN" >>"$TMP/shape.txt"
sleep 0.7
"$CLIENT" shape "$WIN" >>"$TMP/shape.txt"
finish
check "round corners are cut out only without a compositor" bash -c "sed -n 1p $TMP/shape.txt | grep -Eq '^rows [1-9][0-9]+ first [1-9][0-9]*,0 ' && sed -n 2p $TMP/shape.txt | grep -qx 'rows 1 first 0,0 480x320' && sed -n 3p $TMP/shape.txt | grep -Eq '^rows [1-9][0-9]+ first [1-9]'"
check "blursBehind follows the compositor" bash -c "grep '^blurs' $TMP/shape.log | uniq | tr '\n' ' ' | grep -qx 'blurs false blurs true blurs false '"

# ---- dragging out of the window ----------------------------------------------
# drag_out LOG TARGET-ACTION PROBE-ARGS...: press in the probe, move over a
# foreign drop target at 600,0, release.
drag_out() {
    local log="$1" answer="$2"; shift 2
    "$CLIENT" target "$answer" >"$log.target" &
    local target=$!
    probe "$log" 2500 --drag-source "$@"
    xdotool mousemove --window "$WIN" 100 100 mousedown 1; sleep 0.15
    xdotool mousemove 500 100; sleep 0.05; xdotool mousemove 650 50; sleep 0.05; xdotool mousemove 660 60; sleep 0.15
    "$CLIENT" cursor "$WIN" >"$log.cursor"
    xdotool mouseup 1
    wait $target
    finish
}
drag_out "$TMP/dragout.log" copy
check "drag out: a foreign window gets the types, the position and the data" bash -c "grep -q '^enter v5 more=1 first=text/uri-list' $TMP/dragout.log.target && grep -q '^position 660,60 XdndActionCopy' $TMP/dragout.log.target && grep -q '^data file:///tmp/zer0%20drag.txt' $TMP/dragout.log.target"
check "drag out: finished with the action, provider released, image shown" bash -c "grep -q '^event drag_finished copy' $TMP/dragout.log && grep -q '^release' $TMP/dragout.log && ! grep -q '^provide' $TMP/dragout.log && grep -q 'cursor 16x16 hot 4,4 pixel ffff0000' $TMP/dragout.log.cursor"
drag_out "$TMP/dragmove.log" move --drag-move
check "drag out: move" bash -c "grep -q '^position 660,60 XdndActionMove' $TMP/dragmove.log.target && grep -q '^event drag_finished move' $TMP/dragmove.log"
drag_out "$TMP/dragno.log" none
check "drag out: refused" bash -c "grep -q '^leave' $TMP/dragno.log.target && grep -q '^event drag_finished none' $TMP/dragno.log"
probe "$TMP/dragself.log" 1800 --drag-source --drop-custom --drop-action move --drag-move
xdotool mousemove --window "$WIN" 100 100 mousedown 1; sleep 0.1
xdotool mousemove --window "$WIN" 200 150; sleep 0.1; xdotool mousemove --window "$WIN" 210 160; sleep 0.1; xdotool mouseup 1
finish
check "drag inside the window: own type, made on request, moved" bash -c "grep -q '^event drop drop 210.0,160.0 as application/x-zer0 23 bytes action move' $TMP/dragself.log && grep -q '^event drag_finished move' $TMP/dragself.log && test \$(grep -c '^provide' $TMP/dragself.log) -eq 1"
probe "$TMP/dragesc.log" 1500 --drag-source
xdotool windowfocus "$WIN" mousemove --window "$WIN" 100 100 mousedown 1; sleep 0.1
xdotool mousemove 700 400; sleep 0.05; xdotool key Escape; sleep 0.05; xdotool mouseup 1
finish
check "Escape cancels a drag" bash -c "grep -q '^event drag_finished none' $TMP/dragesc.log && ! grep -q 'key escape' $TMP/dragesc.log"
# The cancelling Escape's release goes to another window (focus moved while
# it was held); the next Escape must still reach the app.
probe "$TMP/dragesc2.log" 2500 --drag-source
xdotool windowfocus --sync "$WIN" mousemove --window "$WIN" 100 100 mousedown 1; sleep 0.1
xdotool mousemove 700 400; sleep 0.05; xdotool keydown Escape; sleep 0.05; xdotool mouseup 1
xdotool windowfocus --sync "$(xwininfo -root | awk '/Window id:/ {print $4}')"; xdotool keyup Escape; sleep 0.05
xdotool windowfocus --sync "$WIN"; sleep 0.1; xdotool key Escape
finish
check "Escape after a cancelled drag whose release went elsewhere reaches the app" bash -c "grep -q '^event drag_finished none' $TMP/dragesc2.log && grep -q 'key escape' $TMP/dragesc2.log"
"$PROBE" --backend x11 --ms 1500 --clip-lazy >"$TMP/lazy.log" 2>&1 & sleep 0.6
xclip -selection clipboard -o >"$TMP/lazy1.txt"; xclip -selection clipboard -o >"$TMP/lazy2.txt"
xclip -selection clipboard -o -t application/x-zer0 >"$TMP/lazy3.txt"
echo other | xclip -selection clipboard -i
wait $!
finish
check "lazy clipboard: made once per type, released when replaced" bash -c "grep -qx 'made text/plain;charset=utf-8' $TMP/lazy1.txt && cmp $TMP/lazy1.txt $TMP/lazy2.txt && grep -qx 'made application/x-zer0' $TMP/lazy3.txt && test \$(grep -c '^provide' $TMP/lazy.log) -eq 2 && grep -A1 -B3 '^release' $TMP/lazy.log | grep -q 'clipboard_changed'"

probe "$TMP/wm.log" 1500
xdotool windowsize --sync "$WIN" 600 400
xdotool windowmove --sync "$WIN" 100 50
xdotool windowunmap --sync "$WIN"; xdotool windowmap --sync "$WIN"
"$CLIENT" close "$WIN" >/dev/null
finish
check "resize reported" has "$TMP/wm.log" "event resized 600x400 px 600x400 scale 1.00"
check "move reported" has "$TMP/wm.log" "event moved 100.0,50.0"
check "unmap/map reported as visibility" bash -c "grep -c 'event visible' $TMP/wm.log | grep -qx 3 && grep -q 'event visible false' $TMP/wm.log"
check "WM_DELETE_WINDOW gives close_requested" has "$TMP/wm.log" "event close_requested"

"$PROBE" --backend x11 --ms 500 --mode fullscreen >"$TMP/fs.log" 2>&1
check "fullscreen without a WM fills the display" bash -c "grep -q 'event mode fullscreen' $TMP/fs.log && grep -q 'event resized 1280x800 px 1280x800' $TMP/fs.log"

"$CLIENT" wm 4500 >"$TMP/fakewm.txt" &
WM_PID=$!
sleep 0.3
"$PROBE" --backend x11 --ms 700 --set-mode maximized >"$TMP/max.log" 2>&1
"$PROBE" --backend x11 --ms 700 --set-mode fullscreen >"$TMP/full.log" 2>&1
probe "$TMP/press.log" 1500 --press-actions
xdotool mousemove --window "$WIN" 30 40 click 1
xdotool click 3; xdotool click 2
finish
wait "$WM_PID"
check "EWMH: startMove/startResize/menu/attention/activate messages" bash -c "grep -q '_NET_WM_MOVERESIZE 30 40 8 1 1' $TMP/fakewm.txt && grep -q '_NET_WM_MOVERESIZE 30 40 4 3 1' $TMP/fakewm.txt && grep -q '_GTK_SHOW_WINDOW_MENU 2 30 40' $TMP/fakewm.txt && grep -q '_NET_WM_STATE 1 _NET_WM_STATE_DEMANDS_ATTENTION 0' $TMP/fakewm.txt && grep -q '_NET_ACTIVE_WINDOW 1 ' $TMP/fakewm.txt"
check "EWMH: _NET_WM_STATE requests reach the WM" bash -c "grep -q '_NET_WM_STATE 1 _NET_WM_STATE_MAXIMIZED_VERT _NET_WM_STATE_MAXIMIZED_HORZ' $TMP/fakewm.txt && grep -q '_NET_WM_STATE 1 _NET_WM_STATE_FULLSCREEN 0' $TMP/fakewm.txt"
check "EWMH: mode read back from _NET_WM_STATE" bash -c "grep -q 'event mode maximized' $TMP/max.log && grep -q 'event mode fullscreen' $TMP/full.log"

# ---- keyboard ----------------------------------------------------------------
probe "$TMP/keys.log" 2500
xdotool windowfocus --sync "$WIN"
xdotool type --delay 40 'aé'
xdotool key ctrl+a
xdotool keydown x; sleep 0.8; xdotool keyup x
finish
check "focus reported" has "$TMP/keys.log" "event focus true"
check "key events with physical and logical keys" has "$TMP/keys.log" "event key key_a physical key_a down sym 0x61 ctrl false"
check "typed text arrives as text (ASCII and é)" bash -c "grep -q 'event text \"a\"' $TMP/keys.log && grep -q 'event text \"é\"' $TMP/keys.log"
check "ctrl+a: modifiers, ctrl on the key, no text" bash -c "grep -q 'event modifiers ctrl true' $TMP/keys.log && grep -q 'event key key_a physical key_a down sym 0x61 ctrl true' $TMP/keys.log && test \$(grep -c 'event text \"a\"' $TMP/keys.log) -eq 1"
check "auto-repeat: repeats without fake releases" bash -c "grep -q 'key_x physical key_x down repeat' $TMP/keys.log && test \$(grep -c 'key_x physical key_x up' $TMP/keys.log) -eq 1"

probe "$TMP/ime.log" 1500 --text-input
xdotool windowfocus --sync "$WIN"
xdotool key dead_acute e
finish
check "input method composes dead keys when text input is on" bash -c "grep -q 'event text \"é\"' $TMP/ime.log && ! grep -q 'event text \"e\"' $TMP/ime.log"

# ---- pointer -----------------------------------------------------------------
probe "$TMP/ptr.log" 1500
xdotool mousemove --window "$WIN" 100 100
xdotool click --repeat 2 --delay 80 1
xdotool click 4; xdotool click 5
xdotool mousemove 1000 700
finish
check "pointer enter/motion/leave" bash -c "grep -q 'event pointer_enter' $TMP/ptr.log && grep -q 'event pointer_motion 100.0,100.0' $TMP/ptr.log && grep -q 'event pointer_leave' $TMP/ptr.log"
check "double click counted" has "$TMP/ptr.log" "event pointer_button left down clicks 2 at 100.0,100.0"
check "wheel notches as scroll steps" bash -c "grep -q 'event scroll dx 0.00 dy -40.00 steps 0.00,-1.00 wheel' $TMP/ptr.log && grep -q 'event scroll dx 0.00 dy 40.00 steps 0.00,1.00 wheel' $TMP/ptr.log && test \$(grep -c 'event scroll' $TMP/ptr.log) -eq 2"

export ZER0_X11_XINPUT2=0
probe "$TMP/core.log" 1500
xdotool mousemove --window "$WIN" 100 100
xdotool click --repeat 2 --delay 80 1
xdotool click 4; xdotool click 5
xdotool mousemove 1000 700
finish
probe "$TMP/corelock.log" 1500 --lock locked
xdotool mousemove_relative 10 5
finish
unset ZER0_X11_XINPUT2
check "core pointer fallback (no XInput2): motion, clicks, wheel, leave" bash -c "grep -q 'event pointer_motion 100.0,100.0' $TMP/core.log && grep -q 'clicks 2 at 100.0,100.0' $TMP/core.log && test \$(grep -c 'event scroll' $TMP/core.log) -eq 2 && grep -q 'event pointer_leave' $TMP/core.log && test \$(grep -c 'event pointer_enter' $TMP/core.log) -eq 1"
check "core pointer fallback: locked pointer gives relative motion" bash -c "grep -q 'lock locked true' $TMP/corelock.log && grep -q 'event relative_motion' $TMP/corelock.log && ! grep -q 'event pointer_motion' $TMP/corelock.log"

probe "$TMP/lock.log" 1500 --lock locked
xdotool mousemove_relative 10 5
finish
check "locked pointer gives relative motion" bash -c "grep -q 'lock locked true' $TMP/lock.log && grep -q 'event relative_motion' $TMP/lock.log && ! grep -q 'event pointer_motion' $TMP/lock.log"

probe "$TMP/conf.log" 1200 --lock confined
xdotool mousemove 1000 700
xdotool getmouselocation >"$TMP/loc.txt"
finish
check "confined pointer stays inside the window" bash -c "grep -q 'lock confined true' $TMP/conf.log && grep -q 'x:479 y:319' $TMP/loc.txt"

# ---- clipboard ---------------------------------------------------------------
probe "$TMP/cset.log" 2500 --clip-set 'hello zër0'
timeout 3 xclip -o -selection clipboard >"$TMP/clip_out.txt"
timeout 3 xclip -o -selection clipboard -t TARGETS >"$TMP/targets.txt"
echo -n other | xclip -selection clipboard 2>/dev/null
finish
check "clipboard: zer0 -> xclip" bash -c "test \"\$(cat $TMP/clip_out.txt)\" = 'hello zër0'"
check "clipboard TARGETS offer UTF-8 text aliases" bash -c "grep -qx UTF8_STRING $TMP/targets.txt && grep -qx 'text/plain;charset=utf-8' $TMP/targets.txt && grep -qx TIMESTAMP $TMP/targets.txt"
check "clipboard_changed when another client takes over" has "$TMP/cset.log" "event clipboard_changed clipboard"

echo -n "from xclip ✓" | xclip -selection clipboard 2>/dev/null
"$PROBE" --backend x11 --ms 800 --clip-get >"$TMP/cget.log" 2>&1
check "clipboard: xclip -> zer0" has "$TMP/cget.log" 'event clipboard_data text/plain;charset=utf-8 "from xclip ✓"'
check "clipboard MIME list of a foreign owner" has "$TMP/cget.log" "mimes text/plain;charset=utf-8 UTF8_STRING"
"$PROBE" --backend x11 --ms 300 --clip-set 'own ✓' --clip-get >"$TMP/own.log" 2>&1
check "own selection read back locally" bash -c "grep -q 'event clipboard_data text/plain;charset=utf-8 \"own ✓\"' $TMP/own.log && grep -q 'mimes text/plain;charset=utf-8 text/plain UTF8_STRING STRING TEXT' $TMP/own.log"

"$CLIENT" hog 4000 >/dev/null &
HOG_PID=$!
sleep 0.3
START=$(date +%s%N)
"$PROBE" --backend x11 --ms 3000 --clip-get >"$TMP/hog.log" 2>&1
ELAPSED_MS=$(( ($(date +%s%N) - START) / 1000000 ))
check "unresponsive owner: read fails after the 2 s timeout, pump never blocks" bash -c "grep -q 'event clipboard_data text/plain;charset=utf-8 (none)' $TMP/hog.log && test $ELAPSED_MS -lt 4500"
wait "$HOG_PID"

probe "$TMP/pset.log" 1500 --primary --clip-set 'primary sel'
timeout 3 xclip -o -selection primary >"$TMP/prim_out.txt"
finish
echo -n "xclip primary" | xclip -selection primary 2>/dev/null
"$PROBE" --backend x11 --ms 800 --primary --clip-get >"$TMP/pget.log" 2>&1
check "primary: zer0 -> xclip" bash -c "test \"\$(cat $TMP/prim_out.txt)\" = 'primary sel'"
check "primary: xclip -> zer0" has "$TMP/pget.log" 'event clipboard_data text/plain;charset=utf-8 "xclip primary"'

head -c 786432 /dev/urandom | base64 -w0 >"$TMP/big.txt"
BIG_MD5=$(md5sum <"$TMP/big.txt" | cut -c1-32)
probe "$TMP/bset.log" 3000 --clip-file "$TMP/big.txt"
timeout 5 xclip -o -selection clipboard >"$TMP/big_out.txt"
finish
check "1 MiB clipboard zer0 -> xclip (INCR)" bash -c "test \"\$(md5sum <$TMP/big_out.txt | cut -c1-32)\" = $BIG_MD5"
# xclip only switches to INCR above its big-request limit, so send 10 MiB.
head -c 7864320 /dev/urandom | base64 -w0 >"$TMP/huge.txt"
xclip -selection clipboard <"$TMP/huge.txt" 2>/dev/null
"$PROBE" --backend x11 --ms 3000 --clip-get >"$TMP/bget.log" 2>&1
check "10 MiB clipboard xclip -> zer0 (INCR)" bash -c "test \"\$(grep '^event clipboard_data' $TMP/bget.log | sed -E 's/^event clipboard_data [^ ]+ \"(.*)\"\$/\1/' | tr -d '\n' | md5sum | cut -c1-32)\" = \$(md5sum <$TMP/huge.txt | cut -c1-32)"

# ---- drag and drop -----------------------------------------------------------
probe "$TMP/dnd.log" 1500
"$CLIENT" drop "$WIN" 100 80 >"$TMP/dnd_client.txt"
finish
check "XDND drop: enter, motion, drop with decoded paths" bash -c "grep -q 'event drop enter 100.0,80.0' $TMP/dnd.log && grep -q 'event drop motion 105.0,85.0' $TMP/dnd.log && grep -q 'event drop drop 105.0,85.0 path:/tmp/zer0 drop.txt path:/etc/hosts' $TMP/dnd.log"
check "XDND status and finished answer the source" bash -c "grep -q 'status accept=1 action=XdndActionCopy' $TMP/dnd_client.txt && grep -q 'finished ok=1 action=XdndActionCopy' $TMP/dnd_client.txt"
probe "$TMP/leave.log" 1200
"$CLIENT" leave "$WIN" 10 20 >/dev/null
finish
check "XDND leave" has "$TMP/leave.log" "event drop leave 15.0,25.0"

# ---- displays and scale --------------------------------------------------------
probe "$TMP/dpi.log" 1500
echo 'Xft.dpi: 144' | xrdb -merge
finish
xrdb -load /dev/null
check "display listed from RandR (output, modes, size)" bash -c "grep -Eq '^display 1 screen 1280x800@[0-9.]+ scale 1.00 primary true modes 1 mm 339x212' $TMP/dpi.log"
check "live Xft.dpi change rescales (144 dpi -> 1.5)" has "$TMP/dpi.log" "event resized 480x320 px 720x480 scale 1.50"
check "display_changed on scale change" has "$TMP/dpi.log" "event display_changed 1"
probe "$TMP/hot.log" 2000
xrandr --setmonitor VIRT-1 640/170x400/106+640+400 none
xrandr --output screen --off 2>/dev/null; xrandr --output screen --auto
xrandr --delmonitor VIRT-1
xrandr --output screen --off 2>/dev/null; xrandr --output screen --auto
finish
check "RandR hotplug: displays added and removed, ids stable" bash -c "grep -q 'event display_added 2' $TMP/hot.log && grep -q 'event display_removed 2' $TMP/hot.log && test \"\$(grep 'event window_display' $TMP/hot.log | tail -1)\" = 'event window_display 1'"
ZER0_SCALE=2 "$PROBE" --backend x11 --ms 300 >"$TMP/env.log" 2>&1
check "ZER0_SCALE overrides the scale" has "$TMP/env.log" "event resized 480x320 px 960x640 scale 2.00"

# ---- Vulkan on the native handles (Mesa lavapipe) ------------------------------
# The machine's own driver cannot present to Xvfb.
for f in /usr/share/vulkan/icd.d/lvp_icd*.json; do [ -f "$f" ] && export VK_ICD_FILENAMES=$f VK_DRIVER_FILES=$f; done
if vulkaninfo --summary 2>/dev/null | grep -q VK_KHR_xlib_surface; then
    "$PROBE" --backend x11 --ms 2000 --vulkan >"$TMP/vk.log" 2>&1
    check "Vulkan swapchain from nativeSurface" has "$TMP/vk.log" "vulkan swapchain opaque"
    "$PROBE" --backend x11 --ms 2000 --vulkan --transparent >"$TMP/vka.log" 2>&1
    check "transparent window: ARGB visual gives an alpha swapchain" has "$TMP/vka.log" "vulkan swapchain alpha"
else
    echo "SKIP Vulkan checks (no VK_KHR_xlib_surface)"
fi

# ---- a lost X server -----------------------------------------------------------
Xvfb "$DPY"9 -screen 0 640x480x24 -noreset -nolisten tcp >/dev/null 2>&1 &
LOST=$!
sleep 1
DISPLAY="$DPY"9 "$PROBE" --backend x11 --ms 8000 --frames >"$TMP/lost.log" 2>&1 &
LOST_PROBE=$!
sleep 1
kill -9 "$LOST"
wait "$LOST_PROBE"
check "a lost X server is an event, not the end" bash -c "test $? -eq 0 && grep -q '^event desktop_gone' $TMP/lost.log"

# ---- library tests -------------------------------------------------------------
check "zig build test-lib" zig build test-lib

echo
if [ "$FAILS" -eq 0 ]; then echo "all X11 checks passed"; else echo "$FAILS X11 check(s) failed"; fi
exit $((FAILS > 0))
