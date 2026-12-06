#!/bin/zsh
# Opt-in end-to-end assertion of the tap-recovery state machine.
# Steals focus (activates Finder), so it is NOT part of scripts/test.sh.
set -u

failures=0
ok() { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
skip() { printf 'skip: %s\n' "$*"; }

bin="/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle"
if [[ ! -x "$bin" ]]; then
    skip "recovery probe needs installed app"
    exit 0
fi

perm_out="$("$bin" --permission-status 2>/dev/null)" || perm_out=""
if ! printf '%s' "$perm_out" | /usr/bin/grep -q "^accessibilityTrusted=true$" \
    || ! printf '%s' "$perm_out" | /usr/bin/grep -q "^inputMonitoringGranted=true$"; then
    skip "recovery probe needs both permission grants"
    exit 0
fi
if ! /usr/bin/command -v /usr/bin/osascript >/dev/null 2>&1; then
    skip "recovery probe needs osascript for activation"
    exit 0
fi

tmp="$(mktemp -d)"
# shellcheck disable=SC2064
trap "rm -rf '$tmp'" EXIT
status_file="$tmp/status.json"
export DOCK_CLICK_TOGGLE_SUPPORT_DIR="$tmp"

"$bin" >/dev/null 2>&1 &
child=$!
cleanup() {
    /bin/kill -TERM "$child" 2>/dev/null || true
    sleep 1
    /bin/kill -9 "$child" 2>/dev/null || true
}
trap "cleanup; rm -rf '$tmp'" EXIT INT TERM

# Wait for the isolated instance to reach OK.
before_count="" before_pid=""
i=0
while [[ "$i" -lt 20 ]]; do
    sleep 0.5
    i=$((i + 1))
    if [[ -f "$status_file" ]]; then
        if [[ "$(/usr/bin/plutil -extract state raw -o - "$status_file" 2>/dev/null)" == "OK" ]]; then
            before_count="$(/usr/bin/plutil -extract recoveryCount raw -o - "$status_file" 2>/dev/null)"
            before_pid="$(/usr/bin/plutil -extract pid raw -o - "$status_file" 2>/dev/null)"
            break
        fi
    fi
    /bin/kill -0 "$child" 2>/dev/null || break
done
if [[ -z "$before_count" || -z "$before_pid" ]]; then
    fail "isolated instance never reached OK"
    printf 'FAIL: %s check(s) failed\n' "$failures"
    exit 1
fi
ok "isolated instance reached OK (pid $before_pid)"

/bin/kill -USR1 "$child" 2>/dev/null || true
sleep 0.5
/usr/bin/osascript -e 'tell application "Finder" to activate' >/dev/null 2>&1 || {
    skip "activation unavailable"
    exit 0
}

want=$((before_count + 1))
after_count=""
i=0
while [[ "$i" -lt 10 ]]; do
    sleep 0.5
    i=$((i + 1))
    after_count="$(/usr/bin/plutil -extract recoveryCount raw -o - "$status_file" 2>/dev/null || echo "")"
    if [[ "$after_count" == "$want" ]]; then
        break
    fi
done
if [[ "$after_count" == "$want" ]]; then
    ok "recoveryCount $before_count -> $after_count"
else
    fail "recoveryCount stayed $before_count, expected $want"
fi

after_state="$(/usr/bin/plutil -extract state raw -o - "$status_file" 2>/dev/null || echo "")"
after_pid="$(/usr/bin/plutil -extract pid raw -o - "$status_file" 2>/dev/null || echo "")"
if [[ "$after_state" == "OK" && "$after_pid" == "$before_pid" ]]; then
    ok "state OK after recovery, pid unchanged"
else
    fail "after recovery: state=$after_state pid=$after_pid (was $before_pid)"
fi

/bin/kill -TERM "$child" 2>/dev/null || true
i=0
stopped=""
while [[ "$i" -lt 10 ]]; do
    sleep 0.5
    i=$((i + 1))
    if [[ -f "$status_file" ]]; then
        stopped="$(/usr/bin/plutil -extract state raw -o - "$status_file" 2>/dev/null || echo "")"
        [[ "$stopped" == "STOPPED" ]] && break
    fi
done
if [[ "$stopped" == "STOPPED" ]]; then
    ok "STOPPED after SIGTERM"
else
    fail "expected STOPPED after SIGTERM, got $stopped"
fi

/usr/bin/wait "$child" 2>/dev/null || true
trap - EXIT INT TERM
rm -rf "$tmp"

if [[ "$failures" -gt 0 ]]; then
    printf 'FAIL: %s check(s) failed\n' "$failures"
    exit 1
fi
printf 'ok: recovery probe passes\n'
