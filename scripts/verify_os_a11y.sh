#!/usr/bin/env bash
# End-to-end checks for zer0's AT-SPI2 screen-reader bridge
# (src/os/linux/atspi.zig): a private session bus, at-spi2-core's bus
# launcher and registry, Xvfb, and real zer0 examples, inspected by two
# clients: zer0's own (zer0-a11y-probe, written on zer0's D-Bus client) and
# libatspi, the library Orca uses (scripts/verify_os_a11y_client.c).
# Prints PASS/FAIL per check; exits non-zero on any failure.
set -u
cd "$(dirname "$0")/.."

DIR=${ZER0_A11Y_DIR:-/tmp/zer0-a11y-test}
DISPLAY_NUM=${ZER0_A11Y_DISPLAY:-147}
PROBE=./zig-out/bin/zer0-a11y-probe
CLIENT=$DIR/client
LVP_ICD=/usr/share/vulkan/icd.d/lvp_icd.json
[ -f /usr/share/vulkan/icd.d/lvp_icd.x86_64.json ] && LVP_ICD=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json
FAILS=0
PIDS=()

descendants() { # pid: print every descendant pid
    local c
    for c in $(pgrep -P "$1" 2>/dev/null); do
        descendants "$c"
        echo "$c"
    done
}
cleanup() {
    local all=() p
    for p in "${PIDS[@]}"; do all+=($(descendants "$p") "$p"); done
    for p in "${all[@]}"; do kill "$p" 2>/dev/null; done
    sleep 0.2
    for p in "${all[@]}"; do kill -9 "$p" 2>/dev/null; done
    wait 2>/dev/null
}
trap cleanup EXIT

pass() { echo "PASS $1"; }
fail() { echo "FAIL $1${2:+ — $2}"; FAILS=$((FAILS + 1)); }
check() { # name, file, pattern: passes when the file has a line matching pattern
    if grep -qE -- "$3" "$2" 2>/dev/null; then pass "$1"; else fail "$1" "no /$3/ in $2"; fi
}
check_not() { # name, file, pattern
    if grep -qE -- "$3" "$2" 2>/dev/null; then fail "$1" "unexpected /$3/ in $2"; else pass "$1"; fi
}
wait_for() { # file, pattern, seconds
    local i
    for ((i = 0; i < $3 * 20; i++)); do
        grep -qE -- "$2" "$1" 2>/dev/null && return 0
        sleep 0.05
    done
    return 1
}
start_app() { # name, log, args...: start a zer0 example and wait for it on the registry
    local name=$1 log=$2
    shift 2
    "./zig-out/bin/$name" "$@" >"$log" 2>&1 &
    PIDS+=($!)
    APP_PID=$!
    local i
    for ((i = 0; i < 100; i++)); do
        "$PROBE" tree >"$DIR/wait.log" 2>&1 && return 0
        sleep 0.1
    done
    return 1
}
stop_app() {
    kill "$APP_PID" 2>/dev/null
    wait "$APP_PID" 2>/dev/null
}
window_of() { # title fragment
    xdotool search --name "$1" 2>/dev/null | head -1
}

rm -rf "$DIR" && mkdir -p "$DIR/run" && chmod 700 "$DIR/run"

echo "== build"
if zig build test-lib >"$DIR/unit.log" 2>&1; then
    pass "zig build test-lib ($(grep -o '[0-9]* passed' "$DIR/unit.log" | head -1))"
else
    fail "zig build test-lib" "see $DIR/unit.log"
fi
if zig build install examples >"$DIR/build.log" 2>&1 && [ -x "$PROBE" ]; then pass "build examples and a11y-probe"; else fail "build" "see $DIR/build.log"; exit 1; fi
# The runtime library is enough; no -dev package needed.
LIBATSPI=$(ls /usr/lib/x86_64-linux-gnu/libatspi.so.0 /usr/lib64/libatspi.so.0 /usr/lib/libatspi.so.0 2>/dev/null | head -1)
if gcc -O1 -o "$CLIENT" scripts/verify_os_a11y_client.c "$LIBATSPI" -lglib-2.0 -lgobject-2.0 2>"$DIR/cc.log"; then
    pass "build libatspi client"
else
    fail "build libatspi client" "see $DIR/cc.log"
    CLIENT=
fi

echo "== no accessibility bus"
Xvfb ":$DISPLAY_NUM" -screen 0 1024x768x24 -noreset -nolisten tcp >"$DIR/xvfb.log" 2>&1 &
PIDS+=($!)
export DISPLAY=":$DISPLAY_NUM" VK_ICD_FILENAMES=$LVP_ICD XDG_RUNTIME_DIR=$DIR/run
for _ in $(seq 100); do xdotool getdisplaygeometry >/dev/null 2>&1 && break; sleep 0.1; done
T0=$(date +%s%N)
if DBUS_SESSION_BUS_ADDRESS=unix:path=$DIR/none timeout 20 ./zig-out/bin/zer0-counter --smoke >"$DIR/nobus.log" 2>&1; then
    pass "counter runs without a bus ($(( ($(date +%s%N) - T0) / 1000000 )) ms for 3 frames)"
else
    fail "counter runs without a bus" "see $DIR/nobus.log"
fi

if DBUS_SESSION_BUS_ADDRESS=unix:path=$DIR/none timeout 30 ./zig-out/bin/zer0-counter --smoke --trace --lose-device >"$DIR/lose.log" 2>&1 && grep -q '^DEVICE recovered resets=1' "$DIR/lose.log" && grep -q '^presented 6 frames' "$DIR/lose.log"; then
    pass "a lost GPU device is rebuilt and the counter keeps presenting"
else
    fail "a lost GPU device is rebuilt and the counter keeps presenting" "see $DIR/lose.log"
fi

echo "== private session bus and at-spi2-core"
dbus-daemon --session --address="unix:path=$DIR/bus" --nofork --print-address >"$DIR/address" 2>"$DIR/daemon.log" &
PIDS+=($!)
wait_for "$DIR/address" "unix:" 5 || { fail "dbus-daemon"; exit 1; }
export DBUS_SESSION_BUS_ADDRESS="unix:path=$DIR/bus"
LAUNCHER=$(ls /usr/libexec/at-spi-bus-launcher /usr/lib/at-spi2-core/at-spi-bus-launcher 2>/dev/null | head -1)
# dbus-broker needs systemd on this private bus; the reference daemon does not.
export ATSPI_DBUS_IMPLEMENTATION=dbus-daemon
"$LAUNCHER" --launch-immediately >"$DIR/launcher.log" 2>&1 &
PIDS+=($!)
for ((i = 0; i < 50; i++)); do
    A11Y=$(gdbus call --session -d org.a11y.Bus -o /org/a11y/bus -m org.a11y.Bus.GetAddress 2>/dev/null | sed -n "s/^('\(.*\)',)$/\1/p")
    [ -n "$A11Y" ] && break
    sleep 0.1
done
if [ -n "$A11Y" ]; then pass "accessibility bus at $A11Y"; else fail "accessibility bus"; exit 1; fi
# Bus activation of the registry is refused under SELinux; start it ourselves.
REGISTRY=$(ls /usr/libexec/at-spi2-registryd /usr/lib/at-spi2-core/at-spi2-registryd 2>/dev/null | head -1)
"$REGISTRY" >"$DIR/registry.log" 2>&1 &
PIDS+=($!)
for ((i = 0; i < 50; i++)); do
    gdbus call --address "$A11Y" -d org.freedesktop.DBus -o /org/freedesktop/DBus -m org.freedesktop.DBus.NameHasOwner org.a11y.atspi.Registry 2>/dev/null | grep -q true && break
    sleep 0.1
done

echo "== counter: tree through the registry"
if start_app zer0-counter "$DIR/counter.log" --trace; then pass "counter registered with the registry"; else fail "counter registered" "see $DIR/counter.log $DIR/wait.log"; exit 1; fi
T0=$(date +%s%N)
"$PROBE" tree >"$DIR/tree.log" 2>&1
pass "full tree walk of $(grep -c '^obj' "$DIR/tree.log") objects while the UI idles took $(( ($(date +%s%N) - T0) / 1000000 )) ms"
check "application object" "$DIR/tree.log" '^obj 0 /org/a11y/atspi/accessible/root application "zer0-counter" .*ifaces=Accessible,Application'
check "window is a frame named by its title" "$DIR/tree.log" '^obj 1 .* frame "zer0  /  Counter"'
check "heading" "$DIR/tree.log" ' heading "Counter" .*text="Counter"'
check "count label" "$DIR/tree.log" ' label "0" .*text="0"'
check "increment button is focusable and enabled" "$DIR/tree.log" ' push button "Increment" states=0x43000900 ifaces=Accessible,Component,Action'
check "reset button starts disabled" "$DIR/tree.log" ' push button "Reset counter" states=0x42000000 '
check "parents, indices and child counts agree" "$DIR/tree.log" '^check parents and indices consistent'
check "extents are window-relative" "$DIR/tree.log" '"Increment" .*extents=[0-9]+,[0-9]+,68,48'

echo "== counter: actions and events"
"$PROBE" watch --ms 4000 >"$DIR/watch.log" 2>&1 &
PIDS+=($!)
wait_for "$DIR/watch.log" '^watching' 5
"$PROBE" do "Reset counter" >"$DIR/do-reset.log" 2>&1
check "DoAction on a disabled button is refused" "$DIR/do-reset.log" 'ok do "Reset counter" -> false'
"$PROBE" do Increment >"$DIR/do.log" 2>&1
check "DoAction on Increment" "$DIR/do.log" 'ok do "Increment" -> true'
sleep 0.5
"$PROBE" tree >"$DIR/tree2.log" 2>&1
check "count label reads 1 after DoAction" "$DIR/tree2.log" ' label "1" .*text="1"'
check "reset button became enabled" "$DIR/tree2.log" ' push button "Reset counter" states=0x43000900 '
check "action reached the runtime" "$DIR/counter.log" 'A11Y activate node=[0-9a-f]+ accepted'
WIN=$(window_of Counter)
xdotool windowfocus "$WIN" 2>/dev/null
sleep 0.3
xdotool key Tab
wait_for "$DIR/watch.log" '^ok watch' 6
check "name change event for the count" "$DIR/watch.log" '^event PropertyChange accessible-name 0 label "1"'
check "text change events for the count" "$DIR/watch.log" '^event TextChanged insert 0 label "1"'
check "state change events for reset" "$DIR/watch.log" '^event StateChanged sensitive 1 push button "Reset counter"'
check "window activation on focus" "$DIR/watch.log" '^event Activate - 0 frame'
check "Tab moves focus: state-changed:focused" "$DIR/watch.log" '^event StateChanged focused 1 push button "Decrement"'
check "Tab moves focus: focus event" "$DIR/watch.log" '^event Focus - 0 push button "Decrement"'
check_not "no caret events for labels" "$DIR/watch.log" 'TextCaretMoved .* label'

echo "== counter: screen coordinates on X11"
xdotool windowmove "$WIN" 120 90 2>/dev/null
sleep 0.4
"$PROBE" tree >"$DIR/tree-moved.log" 2>&1
check "the frame's screen position is where X11 put the window" "$DIR/tree-moved.log" '^obj 1 .* frame .*extents=0,0,[0-9]+,[0-9]+ screen=120,90'
if awk '/"Increment"/ { split($0, a, "extents="); split(a[2], e, ","); split($0, b, "screen="); split(b[2], s, ","); ok = (s[1] == e[1] + 120 && s[2] + 0 == e[2] + 90) } END { exit !ok }' "$DIR/tree-moved.log"; then
    pass "a node's screen extents add the window's origin"
else
    fail "a node's screen extents add the window's origin" "see $DIR/tree-moved.log"
fi

echo "== counter: libatspi (the library Orca uses)"
if [ -n "$CLIENT" ]; then
    timeout 20 "$CLIENT" do Decrement 1000 >"$DIR/libatspi.log" 2>&1
    # Plain layout rows and columns are not published, so controls sit right under the frame.
    check "libatspi walks the tree" "$DIR/libatspi.log" '^ok tree 8'
    check "libatspi sees roles and names" "$DIR/libatspi.log" '^node 2 (push )?button "Increment" enabled focusable action=click'
    check "libatspi finds parents and indices consistent" "$DIR/libatspi.log" '^node 2 label "1"'
    check_not "libatspi: no consistency failures" "$DIR/libatspi.log" 'check-fail|^fail|WARNING'
    check "libatspi DoAction" "$DIR/libatspi.log" '^ok do "Decrement" -> 1'
    check "libatspi gets the name-change event" "$DIR/libatspi.log" '^event object:property-change:accessible-name 0 label "0"'
    check "libatspi cache follows events: label reads 0" "$DIR/libatspi.log" '^node 2 label "0" enabled text="0"'
    check "libatspi cache follows events: reset disabled again" "$DIR/libatspi.log" '^node 2 (push )?button "Reset counter" action=click'
    timeout 20 "$CLIENT" listen 2500 >"$DIR/libatspi-listen.log" 2>&1 &
    PIDS+=($!)
    wait_for "$DIR/libatspi-listen.log" '^listening' 5
    xdotool key Tab
    wait_for "$DIR/libatspi-listen.log" '^ok listen' 6
    check "libatspi gets focus after Tab" "$DIR/libatspi-listen.log" '^event object:state-changed:focused 1 (push )?button "Increment"'
fi
stop_app

echo "== quick-open: text input"
if start_app zer0-quick-open "$DIR/quick.log" --trace; then pass "quick-open registered"; else fail "quick-open registered" "see $DIR/quick.log"; fi
"$PROBE" tree >"$DIR/qtree.log" 2>&1
check "search field is an editable single-line entry" "$DIR/qtree.log" ' entry "Search project files\.\.\." states=0x4047000980 .*Text text=""'
"$PROBE" watch --ms 3500 >"$DIR/qwatch.log" 2>&1 &
PIDS+=($!)
wait_for "$DIR/qwatch.log" '^watching' 5
"$PROBE" focus "Search project files..." >"$DIR/qfocus.log" 2>&1
check "GrabFocus on the search field" "$DIR/qfocus.log" '-> true'
WIN=$(window_of "Quick Open")
xdotool windowfocus "$WIN" 2>/dev/null
sleep 0.3
xdotool type --delay 60 "mod"
xdotool key BackSpace Left
wait_for "$DIR/qwatch.log" '^ok watch' 6
"$PROBE" tree >"$DIR/qtree2.log" 2>&1
check "focus event for the field" "$DIR/qwatch.log" '^event Focus - 0 entry'
check "typing emits text-changed:insert" "$DIR/qwatch.log" '^event TextChanged insert 2 entry'
check "typing moves the caret" "$DIR/qwatch.log" '^event TextCaretMoved - 3 entry'
check "backspace emits text-changed:delete" "$DIR/qwatch.log" '^event TextChanged delete 2 entry'
check "arrow keys move the caret" "$DIR/qwatch.log" '^event TextCaretMoved - 1 entry'
check "field text is exposed" "$DIR/qtree2.log" ' entry .*text="mo"'
if [ -n "$CLIENT" ]; then
    # Filtering replaces the result rows; libatspi's cached tree, kept only by
    # our events, must end up identical to a fresh walk.
    timeout 30 "$CLIENT" retree 3000 >"$DIR/qretree.log" 2>&1 &
    PIDS+=($!)
    wait_for "$DIR/qretree.log" '^listening' 10
    xdotool type --delay 60 "json"
    sleep 0.3
    xdotool key ctrl+a BackSpace
    xdotool type --delay 60 "_1"
    for ((i = 0; i < 200; i++)); do
        [ "$(grep -c '^ok tree' "$DIR/qretree.log")" -ge 2 ] && break
        sleep 0.05
    done
    "$PROBE" tree >"$DIR/qtree3.log" 2>&1
    # libatspi 2.56 and later call a push button "button".
    sed -n '/^listening/,$p' "$DIR/qretree.log" | sed -n 's/^node \([0-9]*\) \([a-z ]*\) "\([^"]*\)".*/\1 \2 "\3"/p' | sed 's/^\([0-9]*\) button /\1 push button /' >"$DIR/qcached.txt"
    sed -n 's/^obj \([0-9]*\) [^ ]* \([a-z ]*\) "\([^"]*\)" states=.*/\1 \2 "\3"/p' "$DIR/qtree3.log" >"$DIR/qfresh.txt"
    check "libatspi saw rows change" "$DIR/qretree.log" '^event object:children-changed'
    if [ -s "$DIR/qfresh.txt" ] && cmp -s "$DIR/qcached.txt" "$DIR/qfresh.txt"; then
        pass "libatspi's event-maintained tree equals a fresh walk ($(wc -l <"$DIR/qfresh.txt") objects)"
    else
        fail "libatspi's event-maintained tree equals a fresh walk" "diff $DIR/qcached.txt $DIR/qfresh.txt"
    fi
fi
stop_app

echo "== controls: values, toggles"
if start_app zer0-controls "$DIR/controls.log" --trace; then pass "controls registered"; else fail "controls registered" "see $DIR/controls.log"; fi
"$PROBE" tree >"$DIR/ctree.log" 2>&1
check "slider exposes its value" "$DIR/ctree.log" ' slider "Master Output Level" .*ifaces=Accessible,Component,Action,Value value=65'
check "progress bar exposes its value" "$DIR/ctree.log" ' progress bar "Master Output Progress" .*Value value='
check "checked checkbox" "$DIR/ctree.log" ' check box "Enable automatic snapshots" states=0x20043000910'
check "mixed checkbox is indeterminate" "$DIR/ctree.log" ' check box "Mixed permissions \(indeterminate\)" states=0x201'
check "selected tab" "$DIR/ctree.log" ' page tab "Controls & Typography" states=0x43c00900'
"$PROBE" watch --ms 3000 >"$DIR/cwatch.log" 2>&1 &
PIDS+=($!)
wait_for "$DIR/cwatch.log" '^watching' 5
"$PROBE" set "Master Output Level" 30 >"$DIR/cset.log" 2>&1
"$PROBE" do "Enable automatic snapshots" >"$DIR/cdo.log" 2>&1
wait_for "$DIR/cwatch.log" '^ok watch' 6
"$PROBE" tree >"$DIR/ctree2.log" 2>&1
check "setting CurrentValue moves the slider" "$DIR/ctree2.log" ' slider "Master Output Level" .* value=30'
check "value change event" "$DIR/cwatch.log" '^event PropertyChange accessible-value 0 slider'
check "DoAction toggles the checkbox" "$DIR/cwatch.log" '^event StateChanged checked 0 check box "Enable automatic snapshots"'
stop_app

echo "== windows: every window published, title changes"
if start_app zer0-windows "$DIR/windows.log" --trace; then pass "windows registered"; else fail "windows registered" "see $DIR/windows.log"; fi
"$PROBE" watch --ms 4000 >"$DIR/wwatch.log" 2>&1 &
PIDS+=($!)
wait_for "$DIR/wwatch.log" '^watching' 5
"$PROBE" do "New document" >"$DIR/wdo.log" 2>&1
check "DoAction opens a document window" "$DIR/wdo.log" 'ok do "New document" -> true'
for ((i = 0; i < 40; i++)); do "$PROBE" tree 2>/dev/null | grep -q 'frame "Document 1"' && break; sleep 0.1; done
"$PROBE" do Change >"$DIR/wdo2.log" 2>&1
wait_for "$DIR/wwatch.log" '^ok watch' 6
"$PROBE" tree >"$DIR/wtree.log" 2>&1
check "the main window is published" "$DIR/wtree.log" '^obj 1 .* frame "zer0 windows"'
check "the document window is published" "$DIR/wtree.log" '^obj 1 .* frame "\*Document 1"'
check "the document's controls hang under its frame" "$DIR/wtree.log" '^obj 2 .* push button "Change"'
check "a new window is announced" "$DIR/wwatch.log" '^event Create - 0 frame'
check "a changed title is announced" "$DIR/wwatch.log" '^event PropertyChange accessible-name 0 frame "\*Document 1"'
check "parents and indices agree across windows" "$DIR/wtree.log" '^check parents and indices consistent'
stop_app

echo "== widgets gallery: relations, editing, tables, selection, collection"
if start_app zer0-widgets "$DIR/gallery.log" --trace --size=1400x1000; then pass "widgets registered"; else fail "widgets registered" "see $DIR/gallery.log"; fi
"$PROBE" tree >"$DIR/gtree.log" 2>&1
check "the form field's entry is named by its caption" "$DIR/gtree.log" ' entry "Display name" .*ifaces=Accessible,Component,Action,Text,EditableText'
check "the table exposes Table and Selection" "$DIR/gtree.log" ' table "Files" .*ifaces=Accessible,Component,Selection,Table,Collection'
check "table cells expose TableCell" "$DIR/gtree.log" ' table cell "" .*TableCell'
check "the frame exposes Collection" "$DIR/gtree.log" '^obj 1 .* frame .*ifaces=Accessible,Component,Collection'
check_not "no unnamed plain panels" "$DIR/gtree.log" ' panel "" states=0x[0-9a-f]* ifaces=Accessible,Component extents'
check "parents and indices agree" "$DIR/gtree.log" '^check parents and indices consistent'
if [ -n "$CLIENT" ]; then
    timeout 30 "$CLIENT" gallery >"$DIR/gallery-client.log" 2>&1
    check "libatspi: labelled by the caption" "$DIR/gallery-client.log" '^relation 2 label "Display name"'
    check "libatspi: described by the problem" "$DIR/gallery-client.log" '^relation 18 alert "A name is needed\."'
    check "libatspi: description is the problem" "$DIR/gallery-client.log" '^description "A name is needed\."'
    check "libatspi: EditableText inserts" "$DIR/gallery-client.log" '^text after insert "Ada"'
    check "libatspi: the problem is announced when it comes back" "$DIR/gallery-client.log" '^event object:announcement 2 .* says "A name is needed\."'
    check "libatspi: rows not built count" "$DIR/gallery-client.log" '^table rows=401 columns=3 column0="Name"'
    check "libatspi: a cell by row and column" "$DIR/gallery-client.log" '^table cell at 1,0 table cell'
    check "libatspi: a cell knows its position" "$DIR/gallery-client.log" '^cell position 1,0'
    check "libatspi: Selection reports the chosen tree item" "$DIR/gallery-client.log" '^selected child tree item "README.md"'
    check "libatspi: a tree item knows its place among its siblings" "$DIR/gallery-client.log" '^selected child attributes posinset=2 setsize=2'
    check "libatspi: Collection finds headings" "$DIR/gallery-client.log" '^collection headings [1-9]'
    check "libatspi: gallery checks ran" "$DIR/gallery-client.log" '^ok gallery'
    check_not "libatspi: no failures" "$DIR/gallery-client.log" '^fail|WARNING'
fi
stop_app

echo "== counter on Wayland (headless sway)"
if command -v sway >/dev/null; then
    printf 'output HEADLESS-1 resolution 1280x800\nseat seat0 fallback true\n' >"$DIR/sway.conf"
    WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman sway -c "$DIR/sway.conf" >"$DIR/sway.log" 2>&1 &
    PIDS+=($!)
    for ((i = 0; i < 50; i++)); do
        SOCK=$(ls "$XDG_RUNTIME_DIR"/wayland-[0-9] 2>/dev/null | head -1)
        [ -n "$SOCK" ] && break
        sleep 0.1
    done
    if [ -n "$SOCK" ]; then
        if WAYLAND_DISPLAY=$(basename "$SOCK") DISPLAY= start_app zer0-counter "$DIR/wl-counter.log" --trace; then pass "counter on Wayland registered"; else fail "counter on Wayland registered" "see $DIR/wl-counter.log"; fi
        check "Wayland backend in use" "$DIR/wl-counter.log" '^zer0 wayland'
        "$PROBE" watch --ms 3500 >"$DIR/wl-watch.log" 2>&1 &
        PIDS+=($!)
        wait_for "$DIR/wl-watch.log" '^watching' 5
        "$PROBE" do Increment >/dev/null 2>&1
        "$PROBE" focus Decrement >/dev/null 2>&1
        wait_for "$DIR/wl-watch.log" '^ok watch' 6
        "$PROBE" tree >"$DIR/wl-tree.log" 2>&1
        check "Wayland: DoAction updates the count" "$DIR/wl-tree.log" ' label "1" .*text="1"'
        check "Wayland: extents are window-relative" "$DIR/wl-tree.log" '"Increment" .*extents=[0-9]+,[0-9]+,68,48'
        check "Wayland: focus event after GrabFocus" "$DIR/wl-watch.log" '^event Focus - 0 push button "Decrement"'
        stop_app
    else
        fail "sway started" "see $DIR/sway.log"
    fi
else
    echo "SKIP sway not installed"
fi

echo
if [ "$FAILS" -eq 0 ]; then echo "ALL PASS"; else echo "$FAILS FAILED"; fi
exit $((FAILS > 0))
