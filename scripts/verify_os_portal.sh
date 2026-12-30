#!/usr/bin/env bash
# End-to-end checks of zer0.os's desktop services (src/os/linux/portal.zig):
# file dialogs, opening links and files, notifications and inhibiting,
# against a fake desktop (`zer0-dbus-probe desktop`, built on zer0's own
# D-Bus server side) on a private dbus-daemon, plus the parent-window
# handles on Xvfb and headless sway. Prints PASS/FAIL per check; exits
# non-zero on failure.
#
# Uses its own bus, X display :72 and sway runtime directory; it never talks
# to the desktop it runs on.
set -u
cd "$(dirname "$0")/.."

DIR=/tmp/zer0-portal-test
ADDR="unix:path=$DIR/bus"
PROBE=./zig-out/bin/zer0-dbus-probe
XDISPLAY=:72
FAILS=0
PIDS=()
BUS_PID=
DESK_PID=

cleanup() {
    for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done
    wait 2>/dev/null
}
trap cleanup EXIT

pass() { echo "PASS $1"; }
fail() { echo "FAIL $1${2:+ — $2}"; FAILS=$((FAILS + 1)); }
has() { # name, file, extended regex...: passes when every pattern is in the file
    local name=$1 file=$2
    shift 2
    for pat in "$@"; do
        if ! grep -Eq -- "$pat" "$file"; then
            fail "$name" "missing /$pat/ in $(basename "$file"): $(tr '\n' '|' <"$file" | cut -c1-400)"
            return
        fi
    done
    pass "$name"
}
wait_for() { # file, pattern, seconds
    local i
    for ((i = 0; i < $3 * 20; i++)); do
        grep -q -- "$2" "$1" 2>/dev/null && return 0
        sleep 0.05
    done
    return 1
}
client() { # log, scenario, extra args...
    local log=$1 what=$2
    shift 2
    timeout 15 "$PROBE" client --what "$what" --ms 3000 "$@" >"$log" 2>&1
}
start_bus() {
    rm -f "$DIR/bus" "$DIR/address"
    # Not --session: that would start this machine's own portal and
    # notification services on the test's bus.
    cat >"$DIR/bus.conf" <<'CONF'
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:tmpdir=/tmp</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
CONF
    dbus-daemon --config-file="$DIR/bus.conf" --address="$ADDR" --nofork --print-address >"$DIR/address" 2>"$DIR/daemon.log" &
    BUS_PID=$!
    PIDS+=($BUS_PID)
    wait_for "$DIR/address" "unix:" 5
}
start_desktop() { # log, options...
    local log=$1
    shift
    [ -n "$DESK_PID" ] && kill "$DESK_PID" 2>/dev/null && wait "$DESK_PID" 2>/dev/null
    "$PROBE" desktop --ms 60000 "$@" >"$log" 2>&1 &
    DESK_PID=$!
    PIDS+=($DESK_PID)
    wait_for "$log" "^ready" 5
}
stop_desktop() {
    [ -n "$DESK_PID" ] && kill "$DESK_PID" 2>/dev/null && wait "$DESK_PID" 2>/dev/null
    DESK_PID=
}

rm -rf "$DIR" && mkdir -p "$DIR"
# Never the real one: it would open things on this desktop.
mkdir -p "$DIR/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$#:$1" >>"%s"\n' "$DIR/xdg-open.log" >"$DIR/bin/xdg-open"
chmod +x "$DIR/bin/xdg-open"
export PATH="$DIR/bin:$PATH"
echo "== unit tests"
if zig build test-lib >"$DIR/unit.log" 2>&1; then
    pass "zig build test-lib ($(grep -o '[0-9]* passed' "$DIR/unit.log" | tail -1))"
else
    fail "zig build test-lib" "see $DIR/unit.log"
fi
if ! zig build dbus-probe -- help >"$DIR/build.log" 2>&1; then
    fail "build dbus-probe" "$(tail -5 "$DIR/build.log")"
    exit 1
fi
pass "build dbus-probe"

echo "== private bus and fake desktop"
export DBUS_SESSION_BUS_ADDRESS="$ADDR"
unset WAYLAND_DISPLAY SWAYSOCK DISPLAY
if start_bus; then pass "dbus-daemon at $ADDR"; else fail "dbus-daemon"; exit 1; fi
if start_desktop "$DIR/desk.log"; then pass "fake desktop owns the portal, Notifications and ScreenSaver"; else fail "fake desktop" "$(cat "$DIR/desk.log")"; exit 1; fi

echo "== file dialogs (FileChooser portal)"
client "$DIR/dialog.log" dialog
has "open dialog: accepted, uris decoded to paths" "$DIR/dialog.log" \
    "status=accepted paths=/tmp/zer0 portal/one.txt;/tmp/two.txt; uris=2"
has "open dialog: chosen filter and choices come back" "$DIR/dialog.log" "filter=0 choices=encoding=picked;readonly=picked;"
has "open dialog: options reach the portal (token, multiple, modal, a(sa(us)) filters, a(ssa(ss)s) choices, NUL-terminated folder)" "$DIR/desk.log" \
    "dialog OpenFile parent=- title=Pick some files token=zer0_1 multiple=true directory=false modal=true filters=2 choices=2 folder=/tmp/zer0 portal name=-"
client "$DIR/save.log" save
has "save dialog: SaveFile with current_name" "$DIR/desk.log" "dialog SaveFile .* multiple=false .*name=notes.txt"
has "save dialog: accepted" "$DIR/save.log" "status=accepted"
client "$DIR/deny.log" deny
has "dialog dismissed by the user reports cancelled" "$DIR/deny.log" "file-dialog request=1 status=cancelled paths= uris=0"
client "$DIR/cancel.log" cancel
has "cancelRequest reports cancelled at once" "$DIR/cancel.log" "^cancel true" "status=cancelled"
has "cancel sends Request.Close to the request path" "$DIR/desk.log" "^closed dialog"

echo "== opening (OpenURI portal)"
client "$DIR/uri.log" "open-uri https://ziglang.org/learn/"
has "openUri: accepted" "$DIR/uri.log" "open-result request=1 status=accepted"
has "openUri: the portal got the link" "$DIR/desk.log" "^open-uri https://ziglang.org/learn/ parent=-"
client "$DIR/refuse.log" "open-uri https://refuse.example/"
has "a response other than 0 or 1 reports failed" "$DIR/refuse.log" "status=failed"
mkdir -p "$DIR/docs dir" && echo hi >"$DIR/docs dir/a file.txt"
client "$DIR/openfile.log" "open-file $DIR/docs dir/a file.txt"
has "openPath(open): the file goes as a descriptor (sendFds) to OpenFile" "$DIR/desk.log" "^open-fd OpenFile $DIR/docs dir/a file.txt"
has "openPath(open): accepted" "$DIR/openfile.log" "status=accepted"
client "$DIR/folder.log" "show-folder $DIR/docs dir/a file.txt"
has "openPath(show_in_folder): OpenDirectory with a descriptor" "$DIR/desk.log" "^open-fd OpenDirectory $DIR/docs dir/a file.txt"
client "$DIR/fileuri.log" "open-uri file://$DIR/docs%20dir/a%20file.txt"
has "a file: URI goes to openPath" "$DIR/desk.log" "open-fd OpenFile $DIR/docs dir/a file.txt parent=-\$"
has "a file: URI is answered" "$DIR/fileuri.log" "status=accepted"
client "$DIR/missing.log" "open-file $DIR/no such file"
has "openPath of a missing file fails without a call" "$DIR/missing.log" "status=failed"

echo "== notifications (org.freedesktop.Notifications)"
client "$DIR/notify.log" notify
has "GetCapabilities is asked once, before Notify" "$DIR/desk.log" "^notify-caps"
has "body escaped for a body-markup server" "$DIR/desk.log" "notify app=dev.zer0.probe summary=Build finished body=3 &lt; 4 &amp; done actions=2"
has "a click reports the action with its activation token" "$DIR/notify.log" "notification id=1 kind=activated action=show token=token-1"
has "closing by the user reports dismissed" "$DIR/notify.log" "notification id=1 kind=closed .*reason=dismissed"
has "closeNotification goes to the server and is reported" "$DIR/desk.log" "^notify-close id=2"
has "closeNotification: closed_by_app" "$DIR/notify.log" "notification id=2 kind=closed .*reason=closed_by_app"
[ "$(grep -c '^notify-caps' "$DIR/desk.log")" = 1 ] && pass "capabilities asked once per connection" || fail "capabilities asked once"

echo "== inhibiting (Inhibit portal)"
client "$DIR/inhibit.log" inhibit
has "Inhibit portal gets idle|suspend (8|4) with the reason" "$DIR/desk.log" "^inhibit flags=12 reason=watching a film"
has "inhibited() reports what was granted" "$DIR/inhibit.log" "inhibited idle=true sleep=true logout=false"
has "letting go closes the request" "$DIR/desk.log" "^closed inhibit"
has "released" "$DIR/inhibit.log" "^released true"

echo "== fallbacks: no notification server, Inhibit refused"
start_desktop "$DIR/desk2.log" --no-notifications --no-inhibit
client "$DIR/notify2.log" notify
has "notifications fall back to the portal" "$DIR/desk2.log" "^portal-notify id=zer0-[0-9]+-1 title=Build finished"
has "portal action carries the v2 activation token" "$DIR/notify2.log" "notification id=1 kind=activated action=show token=portal-token"
has "portal notifications close with RemoveNotification" "$DIR/desk2.log" "^portal-remove id=zer0-[0-9]+-2"
has "portal close is reported by zer0" "$DIR/notify2.log" "notification id=2 kind=closed .*reason=closed_by_app"
client "$DIR/inhibit2.log" inhibit
has "refused Inhibit falls back to org.freedesktop.ScreenSaver for idle" "$DIR/desk2.log" "^screensaver-inhibit app=dev.zer0.probe reason=watching a film cookie=101" "^screensaver-uninhibit cookie=101"
has "fallback holds idle only" "$DIR/inhibit2.log" "inhibited idle=true sleep=false logout=false"

echo "== no desktop on the bus"
stop_desktop
client "$DIR/none-dialog.log" dialog
has "dialog without a portal: failed" "$DIR/none-dialog.log" "status=failed"
client "$DIR/none-notify.log" notify
has "notification without any service: failed" "$DIR/none-notify.log" "notification id=1 kind=failed"
client "$DIR/none-inhibit.log" inhibit
has "inhibit without any service: nothing held" "$DIR/none-inhibit.log" "inhibited idle=false sleep=false logout=false"

echo "== parent windows and native idle: X11 (Xvfb $XDISPLAY)"
start_desktop "$DIR/desk3.log"
Xvfb "$XDISPLAY" -screen 0 1024x768x24 -noreset >"$DIR/xvfb.log" 2>&1 &
PIDS+=($!)
for _ in $(seq 100); do DISPLAY=$XDISPLAY xdotool getdisplaygeometry >/dev/null 2>&1 && break; sleep 0.1; done
DISPLAY=$XDISPLAY client "$DIR/x11-parent.log" parent --backend x11
H=$(sed -n 's/^handle //p' "$DIR/x11-parent.log")
case "$H" in x11:[0-9a-f]*) pass "X11 handle is x11:<hex> ($H)" ;; *) fail "X11 handle" "$(cat "$DIR/x11-parent.log")" ;; esac
has "X11 handle reaches FileChooser and OpenURI" "$DIR/desk3.log" "dialog OpenFile parent=$H title=child" "open-uri https://example.org/ parent=$H"
DISPLAY=$XDISPLAY client "$DIR/x11-inhibit.log" inhibit --backend x11
has "X11 idle: XScreenSaverSuspend (partial) and the portal (flags 12)" "$DIR/x11-inhibit.log" "inhibited idle=true sleep=true logout=false native=partial"
has "X11 inhibit asks the portal with the window" "$DIR/desk3.log" "inhibit flags=12 reason=watching a film parent=x11:"

echo "== parent windows and native idle: Wayland (headless sway)"
SW="$DIR/sway"
mkdir -p -m 700 "$SW/run"
printf 'output HEADLESS-1 resolution 1280x800\nseat seat0 fallback true\n' >"$SW/sway.conf"
env -u DISPLAY XDG_RUNTIME_DIR="$SW/run" WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman \
    sway -c "$SW/sway.conf" >"$SW/sway.log" 2>&1 &
PIDS+=($!)
for _ in $(seq 50); do
    WL=$(ls "$SW/run" 2>/dev/null | grep -m1 '^wayland-[0-9]*$')
    [ -n "$WL" ] && break
    sleep 0.1
done
if [ -n "$WL" ]; then
    XDG_RUNTIME_DIR="$SW/run" WAYLAND_DISPLAY=$WL client "$DIR/wl-parent.log" parent --backend wayland
    H=$(sed -n 's/^handle //p' "$DIR/wl-parent.log")
    case "$H" in wayland:?*) pass "Wayland handle from zxdg_exporter_v2 ($H)" ;; *) fail "Wayland handle" "$(cat "$DIR/wl-parent.log")" ;; esac
    has "Wayland handle reaches FileChooser and OpenURI" "$DIR/desk3.log" "dialog OpenFile parent=$H title=child" "open-uri https://example.org/ parent=$H"
    XDG_RUNTIME_DIR="$SW/run" WAYLAND_DISPLAY=$WL client "$DIR/wl-inhibit.log" inhibit --backend wayland
    has "Wayland idle goes to zwp_idle_inhibit_manager_v1 (full)" "$DIR/wl-inhibit.log" "inhibited idle=true sleep=true logout=false native=full"
    has "Wayland leaves only suspend (4) to the portal" "$DIR/desk3.log" "inhibit flags=4 reason=watching a film parent=wayland:"
else
    fail "headless sway" "$(tail -5 "$SW/sway.log")"
fi

echo "== no portal: xdg-open"
stop_desktop
LINK='https://example.org/?a=1&b=$(touch%20x)`id`;"'"'"
client "$DIR/xdg1.log" "open-uri $LINK"
has "openUri without a portal: accepted" "$DIR/xdg1.log" "status=accepted"
client "$DIR/xdg2.log" "show-folder $DIR/docs dir/a file.txt"
wait_for "$DIR/xdg-open.log" "docs dir" 5
if [ "$(cat "$DIR/xdg-open.log")" = "$(printf '1:%s\n1:%s' "$LINK" "$DIR/docs dir")" ]; then
    pass "xdg-open gets the link and the folder untouched, as one argument"
else
    fail "xdg-open arguments" "$(cat "$DIR/xdg-open.log")"
fi
start_desktop "$DIR/desk4.log"

echo "== a dropped bus fails what is open"
"$PROBE" client --what drop --ms 5000 >"$DIR/drop.log" 2>&1 &
DROP=$!
if wait_for "$DIR/drop.log" "^waiting" 5; then
    kill "$BUS_PID"
    wait "$DROP"
    has "open dialog fails when the bus goes away" "$DIR/drop.log" "file-dialog request=1 status=failed"
else
    fail "drop scenario" "$(cat "$DIR/drop.log")"
fi

echo
if [ "$FAILS" -eq 0 ]; then echo "ALL PASS"; else echo "$FAILS FAILED"; fi
exit $((FAILS > 0))
