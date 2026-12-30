#!/usr/bin/env bash
# End-to-end checks for zer0's own D-Bus client (src/os/linux/dbus.zig) and
# the portal-backed desktop settings in src/os/linux/system.zig, under a
# private dbus-daemon. Prints PASS/FAIL per check; exits non-zero on failure.
set -u
cd "$(dirname "$0")/.."

DIR=/tmp/zer0-dbus-test
ADDR="unix:path=$DIR/bus"
PROBE=./zig-out/bin/zer0-dbus-probe
FAILS=0
PIDS=()

cleanup() {
    for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done
    wait 2>/dev/null
}
trap cleanup EXIT

pass() { echo "PASS $1"; }
fail() { echo "FAIL $1${2:+ — $2}"; FAILS=$((FAILS + 1)); }
expect() { # name, command... : passes when the command succeeds
    local name=$1; shift
    if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name"; fi
}
wait_for() { # file, pattern, seconds
    local i
    for ((i = 0; i < $3 * 20; i++)); do
        grep -q -- "$2" "$1" 2>/dev/null && return 0
        sleep 0.05
    done
    return 1
}
start() { # log, args... : run the probe in the background
    local log=$1; shift
    "$PROBE" "$@" >"$log" 2>&1 &
    PIDS+=($!)
}

echo "== unit tests"
if zig build test-lib >"$DIR.unit.log" 2>&1; then
    pass "zig build test-lib ($(grep -o '[0-9]* passed' "$DIR.unit.log" | head -1))"
else
    fail "zig build test-lib" "see $DIR.unit.log"
fi
if ! zig build dbus-probe -- help >/dev/null 2>&1; then
    fail "build dbus-probe"
    exit 1
fi
pass "build dbus-probe"

echo "== private bus"
rm -rf "$DIR" && mkdir -p "$DIR"
dbus-daemon --session --address="$ADDR" --nofork --print-address >"$DIR/address" 2>"$DIR/daemon.log" &
PIDS+=($!)
if wait_for "$DIR/address" "unix:" 5; then pass "dbus-daemon at $ADDR"; else fail "dbus-daemon"; exit 1; fi
export DBUS_SESSION_BUS_ADDRESS="$ADDR"

echo "== client: connect, calls, names, signals"
"$PROBE" selftest >"$DIR/selftest.log" 2>&1
for c in hello listnames getid error-reply async request-name request-name-taken signal call-roundtrip; do
    if grep -qx "ok $c" "$DIR/selftest.log"; then pass "selftest $c"; else fail "selftest $c" "$(grep " $c" "$DIR/selftest.log")"; fi
done

echo "== server: exported object called by busctl and gdbus"
start "$DIR/serve.log" serve --ms 20000
if wait_for "$DIR/serve.log" "^ready" 5; then pass "serve owns org.zer0.Probe"; else fail "serve" "$(cat "$DIR/serve.log")"; fi
BC=(busctl --address="$ADDR" call org.zer0.Probe /org/zer0/Probe)
expect "busctl Echo(s)" test "$("${BC[@]}" org.zer0.Probe Echo s "héllo ✓")" = 's "h\303\251llo \342\234\223"'
expect "busctl Add(ii)" test "$("${BC[@]}" org.zer0.Probe Add ii 40 2)" = "i 42"
expect "busctl Describe() a{sv}" test "$("${BC[@]}" org.zer0.Probe Describe)" = 'a{sv} 3 "name" s "zer0" "version" u 1 "ratio" d 0.5'
expect "busctl Peer.Ping" "${BC[@]}" org.freedesktop.DBus.Peer Ping
OUT=$("${BC[@]}" org.zer0.Probe Nope 2>&1)
expect "unknown method gets an error reply" test "$OUT" = "Call failed: Unknown method"
OUT=$(busctl --address="$ADDR" call org.zer0.Probe /elsewhere org.zer0.Probe Echo s x 2>&1)
expect "unknown object gets an error reply" test "$OUT" = "Call failed: No such object"
OUT=$("${BC[@]}" org.zer0.Probe Add s nope 2>&1)
expect "bad arguments get InvalidArgs" test "$OUT" = "Call failed: expected ii"
expect "gdbus call Echo" test "$(gdbus call --session --dest org.zer0.Probe --object-path /org/zer0/Probe --method org.zer0.Probe.Echo 'from gdbus')" = "('from gdbus',)"
expect "gdbus introspect" sh -c "gdbus introspect --session --dest org.zer0.Probe --object-path /org/zer0/Probe | grep -q 'Describe(out a{sv}'"
timeout 3 dbus-monitor --address "$ADDR" "type='signal',interface='org.zer0.Probe',member='Tick'" >"$DIR/monitor.log" 2>&1 &
PIDS+=($!)
wait_for "$DIR/monitor.log" "NameAcquired" 3
"${BC[@]}" org.zer0.Probe EmitTick s tock >/dev/null
if wait_for "$DIR/monitor.log" 'string "tock"' 3; then pass "emitted signal seen by dbus-monitor"; else fail "emitted signal" "$(cat "$DIR/monitor.log")"; fi
busctl --address="$ADDR" emit /org/zer0/External org.zer0.External Poke s from-busctl
if wait_for "$DIR/serve.log" "got-signal from-busctl" 3; then pass "signal from busctl received"; else fail "signal from busctl"; fi
gdbus emit --session --object-path /x --signal org.zer0.External.Poke "'from-gdbus'" >/dev/null
if wait_for "$DIR/serve.log" "got-signal from-gdbus" 3; then pass "signal from gdbus received"; else fail "signal from gdbus"; fi
"${BC[@]}" org.zer0.Probe Quit >/dev/null
if wait_for "$DIR/serve.log" "^quit" 3; then pass "Quit replies, flushes and exits"; else fail "Quit"; fi

echo "== portal: zer0.os System follows org.freedesktop.portal.Settings"
start "$DIR/portal.log" portal --ms 20000 --scheme 1
wait_for "$DIR/portal.log" "^ready" 5 || fail "fake portal" "$(cat "$DIR/portal.log")"
start "$DIR/watch.log" watch --ms 10000 --changes 2
if wait_for "$DIR/watch.log" "^theme " 5; then
    LINE=$(head -1 "$DIR/watch.log")
    case "$LINE" in "theme dark accent 0.25,0.50,0.75 contrast true reduce-motion true bus true"*) pass "initial ReadOne: dark, accent, high contrast, reduce motion ($LINE)" ;;
        *) fail "initial ReadOne" "$LINE" ;; esac
else fail "watch start" "$(cat "$DIR/watch.log")"; fi
SET=(busctl --address="$ADDR" call org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop org.zer0.FakePortal SetScheme u)
"${SET[@]}" 1 >/dev/null # unchanged: must not produce an event
"${SET[@]}" 2 >/dev/null
if wait_for "$DIR/watch.log" "theme-changed light" 3; then pass "SettingChanged dark -> light through fd()/dispatch()"; else fail "dark -> light" "$(cat "$DIR/watch.log")"; fi
"${SET[@]}" 1 >/dev/null
if wait_for "$DIR/watch.log" "theme-changed dark" 3; then pass "SettingChanged light -> dark"; else fail "light -> dark" "$(cat "$DIR/watch.log")"; fi
expect "no event for an unchanged value" test "$(grep theme-changed "$DIR/watch.log" | tr '\n' ' ')" = "theme-changed light theme-changed dark "
expect "appearance_changed carries every preference" grep -q "^appearance-changed theme light contrast true reduce-motion true" "$DIR/watch.log"
kill "${PIDS[-1]}" "${PIDS[-2]}" 2>/dev/null
wait "${PIDS[-1]}" "${PIDS[-2]}" 2>/dev/null

start "$DIR/portal1.log" portal --ms 20000 --scheme 2 --no-readone
wait_for "$DIR/portal1.log" "^ready" 5
LINE=$("$PROBE" watch --ms 0)
case "$LINE" in "theme light accent 0.25,0.50,0.75"*) pass "portal v1 fallback to Read ($LINE)" ;; *) fail "portal v1 fallback" "$LINE" ;; esac
expect "fallback asked Read after ReadOne failed" grep -q "call Read$" "$DIR/portal1.log"
kill "${PIDS[-1]}" 2>/dev/null
wait "${PIDS[-1]}" 2>/dev/null

LINE=$(ZER0_THEME=dark "$PROBE" watch --ms 0)
case "$LINE" in "theme dark accent none contrast false reduce-motion false bus true"*) pass "bus without portal: env fallback ($LINE)" ;; *) fail "bus without portal" "$LINE" ;; esac
LINE=$(env -u DBUS_SESSION_BUS_ADDRESS XDG_RUNTIME_DIR=/nonexistent GTK_THEME=Adwaita:dark "$PROBE" watch --ms 0)
case "$LINE" in "theme dark accent none contrast false reduce-motion false bus false"*) pass "no bus: GTK_THEME fallback ($LINE)" ;; *) fail "no bus" "$LINE" ;; esac
LINE=$(DBUS_SESSION_BUS_ADDRESS="unix:path=$DIR/missing;$ADDR" "$PROBE" watch --ms 0)
case "$LINE" in *"bus true"*) pass "address list: skips a dead entry" ;; *) fail "address list" "$LINE" ;; esac

echo
if [ "$FAILS" -eq 0 ]; then echo "ALL PASS"; else echo "$FAILS FAILED"; fi
exit $((FAILS > 0))
