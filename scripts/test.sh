#!/bin/zsh
set -u

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
failures=0

ok() { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
skip() { printf 'skip: %s\n' "$*"; }

# ---------- unit ----------
run_unit_tests() {
    local tmpdir
    tmpdir="$(mktemp -d)"
    if /usr/bin/swiftc -D DOCK_CLICK_TOGGLE_TEST \
        "$repo_dir/Sources/DockClickToggle/main.swift" \
        "$repo_dir/tests/UnitTests.swift" \
        -o "$tmpdir/unit-tests" \
        -framework AppKit -framework ApplicationServices \
        -framework CoreGraphics -framework ServiceManagement 2>"$tmpdir/build.log"; then
        if "$tmpdir/unit-tests"; then
            ok "unit tests pass"
        else
            fail "unit tests failed"
        fi
    else
        fail "unit tests did not compile"
        cat "$tmpdir/build.log"
    fi
    rm -rf "$tmpdir"
}

# ---------- policy ----------
check_launch_agent() {
    local rendered
    rendered="$(mktemp)"
    cp "$repo_dir/packaging/local.dock-click-toggle.plist.template" "$rendered"
    # plist template must not contain StartInterval
    if /usr/bin/grep -q "StartInterval" "$rendered"; then
        fail "plist contains StartInterval"
    else
        ok "plist has no StartInterval"
    fi
    # KeepAlive.SuccessfulExit must be raw false
    if /usr/bin/plutil -extract KeepAlive.SuccessfulExit raw -o - "$rendered" 2>/dev/null | /usr/bin/grep -q "false"; then
        ok "plist KeepAlive.SuccessfulExit=false"
    else
        fail "plist KeepAlive.SuccessfulExit is not false"
    fi
    if [[ "$(/usr/bin/plutil -extract ThrottleInterval raw -o - "$rendered" 2>/dev/null)" == "60" ]]; then
        ok "plist ThrottleInterval=60"
    else
        fail "plist ThrottleInterval is not 60"
    fi
    rm -f "$rendered"

    # launcher must block in open -W and map FAIL|STOPPED to 0
    if /usr/bin/grep -q "open -W" "$repo_dir/scripts/start-via-open.sh"; then
        ok "launcher uses open -W"
    else
        fail "launcher missing open -W"
    fi
    if /usr/bin/grep -q "status.json" "$repo_dir/scripts/start-via-open.sh"; then
        ok "launcher reads status.json"
    else
        fail "launcher does not read status.json"
    fi
    if /usr/bin/grep -q "FAIL" "$repo_dir/scripts/start-via-open.sh" && /usr/bin/grep -q "STOPPED" "$repo_dir/scripts/start-via-open.sh"; then
        ok "launcher maps FAIL|STOPPED"
    else
        fail "launcher missing FAIL|STOPPED mapping"
    fi

    # main.swift must have no repeating timer in normal path
    local stripped
    stripped="$(/usr/bin/sed -e 's#//.*##' "$repo_dir/Sources/DockClickToggle/main.swift")"
    # Only permitted timer is the Task 0.4 modal-alert fallback inside promptFatalError.
    local timer_count
    timer_count="$(printf '%s' "$stripped" | /usr/bin/grep -c "Timer.scheduledTimer" || true)"
    if [[ "$timer_count" == "0" ]]; then
        ok "main.swift has no Timer.scheduledTimer"
    elif [[ "$timer_count" == "1" ]] && /usr/bin/grep -q "promptFatalError" "$repo_dir/Sources/DockClickToggle/main.swift"; then
        # Verify the single occurrence is inside promptFatalError via awk function tracking.
        if /usr/bin/awk '/private func promptFatalError\(/{infunc=1} infunc&&/Timer.scheduledTimer/{found=1} /^    (private func|func) /&&!/promptFatalError/{if(infunc&&!found)bad=1; infunc=0} END{exit(!(found&&!bad))}' \
            "$repo_dir/Sources/DockClickToggle/main.swift"; then
            ok "main.swift timer only as modal fallback in promptFatalError"
        else
            fail "main.swift Timer.scheduledTimer outside promptFatalError"
        fi
    else
        fail "main.swift has $timer_count Timer.scheduledTimer occurrences"
    fi
    if printf '%s' "$stripped" | /usr/bin/grep -q "makeTimerSource"; then
        fail "main.swift still uses makeTimerSource"
    else
        ok "main.swift has no makeTimerSource"
    fi
    if printf '%s' "$stripped" | /usr/bin/grep -q "startHeartbeat"; then
        fail "main.swift still references startHeartbeat"
    else
        ok "main.swift has no startHeartbeat"
    fi
    if printf '%s' "$stripped" | /usr/bin/grep -q "heartbeatTimer"; then
        fail "main.swift still references heartbeatTimer"
    else
        ok "main.swift has no heartbeatTimer"
    fi
    # asyncAfter only in recovery path; allow it, but require requestRecovery/attemptRecovery exist
    if /usr/bin/grep -q "requestRecovery" "$repo_dir/Sources/DockClickToggle/main.swift" && \
       /usr/bin/grep -q "attemptRecovery" "$repo_dir/Sources/DockClickToggle/main.swift"; then
        ok "main.swift has requestRecovery/attemptRecovery"
    else
        fail "main.swift missing requestRecovery/attemptRecovery"
    fi
    # asyncAfter appears only in the recovery backoff (attemptRecovery).
    local async_total
    async_total="$(printf '%s' "$stripped" | /usr/bin/grep -c "asyncAfter" || true)"
    if [[ "$async_total" == "1" ]] && /usr/bin/awk '/func attemptRecovery\(/{infunc=1} infunc&&/asyncAfter/{found=1} infunc&&/^    \}/{infunc=0} END{exit(!found)}' \
        "$repo_dir/Sources/DockClickToggle/main.swift"; then
        ok "asyncAfter only in recovery path"
    else
        fail "asyncAfter outside recovery path"
    fi
    # modal-alert fallback timer inside promptFatalError is permitted; SIGUSR1 hook required
    if /usr/bin/grep -q 'signal(SIGUSR1, SIG_IGN)' "$repo_dir/Sources/DockClickToggle/main.swift"; then
        ok "main.swift has SIGUSR1 hook"
    else
        fail "main.swift missing SIGUSR1 hook"
    fi
}

# ---------- supervisor policy (needs Aqua) ----------
check_supervisor_policy() {
    if [[ -z "${AQUA_SESSION:-}" && "$(/usr/bin/whoami)" != "" ]]; then
        # LaunchServices stub test requires a GUI session; detect via WindowServer
        if ! /usr/bin/pgrep -x WindowServer >/dev/null 2>&1; then
            skip "supervisor policy needs Aqua session (no WindowServer)"
            return 0
        fi
    fi
    local sandbox stub_src stub_app stub_contents
    sandbox="$(mktemp -d)"
    # shellcheck disable=SC2064
    trap "rm -rf '$sandbox'" EXIT
    stub_src="$sandbox/stub.swift"
    stub_app="$sandbox/DockClickToggleStub.app"
    stub_contents="$stub_app/Contents/MacOS"
    mkdir -p "$stub_contents"
    cat > "$stub_src" <<'SWIFT'
import Foundation
let bundle = Bundle.main
let cfgURL = bundle.url(forResource: "stub-config", withExtension: "plist")!
let cfg = NSDictionary(contentsOf: cfgURL) as! [String: String]
let statusPath = cfg["statusPath"]!
let state = cfg["state"]!
if state == "__IGNORE_TERM__" {
    signal(SIGTERM, SIG_IGN)
    try! "{\"state\": \"RECOVERING\"}".write(toFile: statusPath, atomically: true, encoding: .utf8)
    while true { sleep(60) }
}
if state == "__DELETE__" {
    try? FileManager.default.removeItem(atPath: statusPath)
} else {
    let payload = "{\"state\": \"\(state)\", \"pid\": \(getpid()), \"version\": \"1.1.0\", \"accessibilityTrusted\": true, \"inputMonitoringGranted\": true, \"eventTapCreated\": true, \"lastStartedAt\": \"x\", \"lastUpdatedAt\": \"x\", \"lastUpdatedUnix\": 0, \"lastError\": null}"
    try! payload.write(toFile: statusPath, atomically: true, encoding: .utf8)
}
// Stay alive briefly so the test can prove open -W blocks.
sleep(2)
SWIFT
    cat > "$sandbox/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>local.dock-click-toggle.supervisor-test</string>
    <key>CFBundleExecutable</key>
    <string>DockClickToggleStub</string>
    <key>CFBundleName</key>
    <string>DockClickToggleStub</string>
</dict>
</plist>
PLIST
    if ! /usr/bin/swiftc "$stub_src" -o "$stub_contents/DockClickToggleStub" -framework Foundation 2>/dev/null; then
        skip "supervisor policy needs swiftc stub build"
        rm -rf "$sandbox"
        trap - EXIT
        return 0
    fi
    mkdir -p "$stub_app/Contents"
    cp "$sandbox/Info.plist" "$stub_app/Contents/Info.plist"
    /usr/bin/codesign -f --sign - "$stub_app" 2>/dev/null || true

    write_stub_config() {
        local home="$1" state="$2"
        mkdir -p "$stub_app/Contents/Resources"
        cat > "$stub_app/Contents/Resources/stub-config.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>statusPath</key>
    <string>$home/Library/Application Support/DockClickToggle/status.json</string>
    <key>state</key>
    <string>$state</string>
</dict>
</plist>
PLIST
    }

    run_case() {
        local state="$1" expect="$2" desc="$3"
        local home="$sandbox/home-$desc"
        mkdir -p "$home/Library/Application Support/DockClickToggle"
        write_stub_config "$home" "$state"
        local start end elapsed code
        start=$(/bin/date +%s)
        HOME="$home" DOCK_CLICK_TOGGLE_APP_PATH="$stub_app" DOCK_CLICK_TOGGLE_PROCESS_NAME="DockClickToggleStub" \
            /bin/zsh "$repo_dir/scripts/start-via-open.sh" 2>/dev/null
        code=$?
        end=$(/bin/date +%s)
        elapsed=$((end - start))
        if [[ "$code" == "$expect" ]]; then
            ok "supervisor $desc -> $expect"
        else
            fail "supervisor $desc expected $expect got $code"
        fi
        if [[ "$desc" == "FAIL" ]]; then
            if [[ "$elapsed" -ge 1 ]]; then
                ok "supervisor FAIL blocks in open -W (${elapsed}s)"
            else
                fail "supervisor FAIL did not block (elapsed ${elapsed}s)"
            fi
        fi
    }

    run_case "STOPPED" 0 "STOPPED"
    run_case "OK" 1 "OK"
    run_case "ATTENTION" 1 "ATTENTION"
    run_case "__DELETE__" 1 "no-status"
    run_case "FAIL" 0 "FAIL"
    # SIGTERM-tolerance: a pre-existing stuck instance (ignores SIGTERM) must be
    # SIGKILLed by stop_previous within ~4s, then the fresh launch proceeds.
    local stuck_home="$sandbox/home-stuck"
    mkdir -p "$stuck_home/Library/Application Support/DockClickToggle"
    write_stub_config "$stuck_home" "__IGNORE_TERM__"
    HOME="$stuck_home" "$stub_app/Contents/MacOS/DockClickToggleStub" &
    sleep 1
    write_stub_config "$stuck_home" "OK"
    local t0 t1 dt code
    t0=$(/bin/date +%s)
    HOME="$stuck_home" DOCK_CLICK_TOGGLE_APP_PATH="$stub_app" DOCK_CLICK_TOGGLE_PROCESS_NAME="DockClickToggleStub" \
        /bin/zsh "$repo_dir/scripts/start-via-open.sh" 2>/dev/null || code=$?
    code=${code:-0}
    t1=$(/bin/date +%s)
    dt=$((t1 - t0))
    /usr/bin/pkill -9 -x DockClickToggleStub 2>/dev/null || true
    if [[ "$dt" -le 10 && "$dt" -ge 3 ]]; then
        ok "supervisor kills stuck app (${dt}s)"
    else
        fail "supervisor did not kill stuck app in 3-10s (${dt}s)"
    fi
    rm -rf "$sandbox"
    trap - EXIT
}

# ---------- diagnose fixture ----------
check_diagnose_fixture() {
    local sandbox install_dir app status_json
    sandbox="$(mktemp -d)"
    install_dir="$sandbox/install"
    app="$install_dir/DockClickToggle.app"
    mkdir -p "$app/Contents/Resources" "$sandbox/home/Library/Application Support/DockClickToggle"
    cp "$repo_dir/scripts/start-via-open.sh" "$app/Contents/Resources/start-via-open.sh"
    # rendered plist like install.sh does
    cp "$repo_dir/packaging/local.dock-click-toggle.plist.template" "$sandbox/plist.plist"
    /usr/libexec/PlistBuddy -c "Set :ProgramArguments:1 $app/Contents/Resources/start-via-open.sh" "$sandbox/plist.plist"
    status_json="$sandbox/home/Library/Application Support/DockClickToggle/status.json"
    printf '{"state":"OK","pid":1,"version":"1.1.0","accessibilityTrusted":true,"inputMonitoringGranted":true,"eventTapCreated":true,"lastStartedAt":"x","lastUpdatedAt":"x","lastUpdatedUnix":0,"lastError":null}' > "$status_json"
    local out
    out=$(HOME="$sandbox/home" INSTALL_DIR="$install_dir" /bin/zsh "$repo_dir/scripts/diagnose.sh" --json)
    if printf '%s' "$out" | /usr/bin/grep -q "launchAgentProgramArguments"; then
        ok "diagnose reports launcher program arguments"
    else
        fail "diagnose missing launchAgentProgramArguments"
    fi
    if printf '%s' "$out" | /usr/bin/grep -q "launchAgentKeepAlive"; then
        ok "diagnose reports KeepAlive"
    else
        fail "diagnose missing launchAgentKeepAlive"
    fi
    if printf '%s' "$out" | /usr/bin/grep -q "launchAgentStartInterval"; then
        ok "diagnose reports StartInterval"
    else
        fail "diagnose missing launchAgentStartInterval"
    fi
    if printf '%s' "$out" | /usr/bin/grep -q "launchAgentThrottleInterval"; then
        ok "diagnose reports ThrottleInterval"
    else
        fail "diagnose missing launchAgentThrottleInterval"
    fi
    if printf '%s' "$out" | /usr/bin/grep -q "statusAgeSeconds"; then
        fail "diagnose still has statusAgeSeconds"
    else
        ok "diagnose has no statusAgeSeconds"
    fi
    rm -rf "$sandbox"
}

run_unit_tests
check_launch_agent
check_supervisor_policy
check_diagnose_fixture

if [[ "$failures" -gt 0 ]]; then
    printf 'FAIL: %s check(s) failed\n' "$failures"
    exit 1
fi
printf 'ok: all test layers pass\n'
