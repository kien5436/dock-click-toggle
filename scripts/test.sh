#!/bin/zsh
set -u

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
failures=0

ok() { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
skip() { printf 'skip: %s\n' "$*"; }

# ---------- unit ----------
run_unit_tests() {
    if (cd "$repo_dir" && /usr/bin/swift test --parallel); then
        ok "unit tests pass"
    else
        fail "unit tests failed"
    fi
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
    stripped="$(/usr/bin/sed -e 's#//.*##' "$repo_dir/Sources/DockClickToggle/DockClickToggle.swift")"
    # Only permitted timer is the Task 0.4 modal-alert fallback inside promptFatalError.
    local timer_count
    timer_count="$(printf '%s' "$stripped" | /usr/bin/grep -c "Timer.scheduledTimer" || true)"
    if [[ "$timer_count" == "0" ]]; then
        ok "main.swift has no Timer.scheduledTimer"
    elif [[ "$timer_count" == "1" ]] && /usr/bin/grep -q "promptFatalError" "$repo_dir/Sources/DockClickToggle/DockClickToggle.swift"; then
        # Verify the single occurrence is inside promptFatalError via function-range extraction.
        if /usr/bin/awk '/private func promptFatalError\(error:/{flag=1; next} flag && /^[ \t]*(private[ \t]+)?func[ \t]/{flag=0} flag' \
            "$repo_dir/Sources/DockClickToggle/DockClickToggle.swift" | /usr/bin/grep -q "Timer.scheduledTimer"; then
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
    if /usr/bin/grep -q "requestRecovery" "$repo_dir/Sources/DockClickToggle/DockClickToggle.swift" && \
       /usr/bin/grep -q "attemptRecovery" "$repo_dir/Sources/DockClickToggle/DockClickToggle.swift"; then
        ok "main.swift has requestRecovery/attemptRecovery"
    else
        fail "main.swift missing requestRecovery/attemptRecovery"
    fi
    # asyncAfter appears only in the recovery backoff (attemptRecovery).
    local async_total
    async_total="$(printf '%s' "$stripped" | /usr/bin/grep -c "asyncAfter" || true)"
    if [[ "$async_total" == "1" ]] && /usr/bin/awk '/func attemptRecovery\(/{flag=1; next} flag && /^[ \t]*(private[ \t]+)?func[ \t]/{flag=0} flag' \
        "$repo_dir/Sources/DockClickToggle/DockClickToggle.swift" | /usr/bin/grep -q "asyncAfter"; then
        ok "asyncAfter only in recovery path"
    else
        fail "asyncAfter outside recovery path"
    fi
    # modal-alert fallback timer inside promptFatalError is permitted; SIGUSR1 hook required
    if /usr/bin/grep -q 'signal(SIGUSR1, SIG_IGN)' "$repo_dir/Sources/DockClickToggle/DockClickToggle.swift"; then
        ok "main.swift has SIGUSR1 hook"
    else
        fail "main.swift missing SIGUSR1 hook"
    fi
    # Granted permissions only take effect in a fresh process, so the fatal
    # alert must offer Quit, never an in-process Retry.
    if /usr/bin/grep -q 'addButton(withTitle: "Retry")' "$repo_dir/Sources/DockClickToggle/DockClickToggle.swift"; then
        fail "fatal alert still offers Retry"
    else
        ok "fatal alert has no Retry button"
    fi
}

# ---------- supervisor stub builder (shared) ----------
# Builds the LaunchServices stub app into $1 and sets SUPERVISOR_STUB_APP.
# Returns nonzero when the stub cannot be built (callers skip).
SUPERVISOR_STUB_APP=""
make_supervisor_stub() {
    local sandbox="$1"
    local stub_src="$sandbox/stub.swift"
    local stub_app="$sandbox/DockClickToggleStub.app"
    local stub_contents="$stub_app/Contents/MacOS"
    mkdir -p "$stub_contents"
    cat > "$stub_src" <<'SWIFT'
import Foundation
let bundle = Bundle.main
let cfgURL = bundle.url(forResource: "stub-config", withExtension: "plist")!
let cfg = NSDictionary(contentsOf: cfgURL) as! [String: String]
let statusPath = cfg["statusPath"]!
let state = cfg["state"]!
let startsPath = cfg["startsPath"] ?? ""
if !startsPath.isEmpty {
    if FileManager.default.fileExists(atPath: startsPath) {
        if let fh = try? FileHandle(forWritingTo: URL(fileURLWithPath: startsPath)) {
            try? fh.seekToEnd()
            fh.write(Data("1\n".utf8))
            try? fh.close()
        }
    } else {
        try? "1\n".write(toFile: startsPath, atomically: true, encoding: .utf8)
    }
}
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
        return 1
    fi
    mkdir -p "$stub_app/Contents"
    cp "$sandbox/Info.plist" "$stub_app/Contents/Info.plist"
    /usr/bin/codesign -f --sign - "$stub_app" 2>/dev/null || true
    SUPERVISOR_STUB_APP="$stub_app"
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
    local sandbox stub_app
    sandbox="$(mktemp -d)"
    # shellcheck disable=SC2064
    trap "rm -rf '$sandbox'" EXIT
    if ! make_supervisor_stub "$sandbox"; then
        skip "supervisor policy needs swiftc stub build"
        rm -rf "$sandbox"
        trap - EXIT
        return 0
    fi
    stub_app="$SUPERVISOR_STUB_APP"

    write_stub_config() {
        local home="$1" state="$2" starts="${3:-}"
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
    <key>startsPath</key>
    <string>$starts</string>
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

# ---------- launchd supervision (real launchd, hermetic stub job) ----------
check_launchd_supervision() {
    if ! /bin/launchctl print "gui/$UID" >/dev/null 2>&1; then
        skip "launchd supervision needs GUI login domain"
        return 0
    fi
    if ! /usr/bin/pgrep -x WindowServer >/dev/null 2>&1; then
        skip "launchd supervision needs Aqua session (no WindowServer)"
        return 0
    fi
    local sandbox stub_app
    sandbox="$(mktemp -d)"
    if ! make_supervisor_stub "$sandbox"; then
        skip "launchd supervision needs swiftc stub build"
        rm -rf "$sandbox"
        return 0
    fi
    stub_app="$SUPERVISOR_STUB_APP"
    local label="local.dock-click-toggle.launchd-check.$RANDOM"
    local plist="$sandbox/job.plist"
    local log_out="$sandbox/stdout.log"
    local log_err="$sandbox/stderr.log"
    local cleaned=0
    cleanup_launchd_job() {
        if [[ "$cleaned" == "0" ]]; then
            cleaned=1
            /bin/launchctl bootout "gui/$UID" "$plist" 2>/dev/null || true
            /usr/bin/pkill -9 -x DockClickToggleStub 2>/dev/null || true
        fi
    }
    # shellcheck disable=SC2064
    trap "cleanup_launchd_job; rm -rf '$sandbox'" EXIT

    run_launchd_case() {
        local state="$1" want="$2" desc="$3" wait_secs="$4"
        local home="$sandbox/home-$desc"
        local starts="$sandbox/starts-$desc"
        mkdir -p "$home/Library/Application Support/DockClickToggle"
        rm -f "$starts"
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
    <key>startsPath</key>
    <string>$starts</string>
</dict>
</plist>
PLIST
        # HOME must be set by the wrapper, not the plist, so launchd's own
        # HOME cannot win.
        cat > "$sandbox/wrapper-$desc.sh" <<WRAPPER
#!/bin/zsh
export HOME="$home"
exec /bin/zsh "$repo_dir/scripts/start-via-open.sh"
WRAPPER
        /bin/chmod +x "$sandbox/wrapper-$desc.sh"
        cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/zsh</string>
        <string>$sandbox/wrapper-$desc.sh</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>ThrottleInterval</key>
    <integer>1</integer>
    <key>StandardErrorPath</key>
    <string>$log_err</string>
    <key>StandardOutPath</key>
    <string>$log_out</string>
    <key>EnvironmentVariables</key>
    <dict>
        <key>DOCK_CLICK_TOGGLE_APP_PATH</key>
        <string>$stub_app</string>
        <key>DOCK_CLICK_TOGGLE_PROCESS_NAME</key>
        <string>DockClickToggleStub</string>
    </dict>
</dict>
</plist>
PLIST
        /bin/launchctl bootout "gui/$UID" "$plist" 2>/dev/null || true
        if ! /bin/launchctl bootstrap "gui/$UID" "$plist" 2>/dev/null; then
            fail "launchd $desc: bootstrap failed"
            return
        fi
        local i count=0
        for i in $(/usr/bin/seq 1 $((wait_secs * 2))); do
            sleep 0.5
            if [[ -f "$starts" ]]; then
                count=$(/usr/bin/wc -l < "$starts" | /usr/bin/tr -d ' ')
            fi
            if [[ "$want" == "many" && "$count" -ge 2 ]]; then
                break
            fi
        done
        if [[ -f "$starts" ]]; then
            count=$(/usr/bin/wc -l < "$starts" | /usr/bin/tr -d ' ')
        fi
        if [[ "$want" == "many" ]]; then
            if [[ "$count" -ge 2 ]]; then
                ok "launchd relaunches on nonzero launcher exit ($count starts)"
            else
                fail "launchd $desc expected >=2 starts got $count"
            fi
        else
            if [[ "$count" == "1" ]]; then
                ok "launchd stays down on FAIL (1 start)"
            else
                fail "launchd $desc expected 1 start got $count"
            fi
        fi
        /bin/launchctl bootout "gui/$UID" "$plist" 2>/dev/null || true
        sleep 1
    }

    run_launchd_case "OK" many "restart" 8
    run_launchd_case "FAIL" one "staydown" 6

    cleanup_launchd_job
    if /bin/launchctl print "gui/$UID/$label" >/dev/null 2>&1; then
        fail "launchd check cleanup left job loaded"
    else
        ok "launchd check cleanup"
    fi
    if /usr/bin/pgrep -x DockClickToggleStub >/dev/null 2>&1; then
        fail "launchd check cleanup left stub running"
    else
        ok "launchd stub stopped"
    fi
    rm -rf "$sandbox"
    trap - EXIT
}

# ---------- single instance ----------
check_single_instance() {
    if ! /usr/bin/pgrep -x DockClickToggle >/dev/null 2>&1; then
        skip "single instance needs running app"
        return 0
    fi
    local bin="/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle"
    if [[ ! -x "$bin" ]]; then
        skip "single instance needs installed app"
        return 0
    fi
    local status_file="$HOME/Library/Application Support/DockClickToggle/status.json"
    local before_pid before_updated
    before_pid="$(/usr/bin/plutil -extract pid raw -o - "$status_file" 2>/dev/null || echo "")"
    before_updated="$(/usr/bin/plutil -extract lastUpdatedAt raw -o - "$status_file" 2>/dev/null || echo "")"
    local err code child
    err="$(mktemp)"
    "$bin" 2>"$err" &
    child=$!
    sleep 2
    if /bin/kill -0 "$child" 2>/dev/null; then
        /bin/kill -9 "$child" 2>/dev/null || true
        wait "$child" 2>/dev/null || true
        rm -f "$err"
        fail "second instance did not exit promptly"
        return
    fi
    wait "$child"; code=$?
    if [[ "$code" == "0" ]]; then
        ok "second launch refused (exit 0)"
    else
        fail "second launch exit $code, expected 0"
    fi
    if /usr/bin/grep -q "another instance is already running" "$err"; then
        ok "second launch explains refusal on stderr"
    else
        fail "second launch missing refusal message on stderr"
    fi
    rm -f "$err"
    local after_pid after_updated
    after_pid="$(/usr/bin/plutil -extract pid raw -o - "$status_file" 2>/dev/null || echo "")"
    after_updated="$(/usr/bin/plutil -extract lastUpdatedAt raw -o - "$status_file" 2>/dev/null || echo "")"
    if [[ "$before_pid" == "$after_pid" && "$before_updated" == "$after_updated" ]]; then
        ok "status.json untouched by second launch"
    else
        fail "status.json changed by second launch"
    fi
}

# ---------- login item commands (read-only) ----------
check_login_item_commands() {
    local bin="$repo_dir/.build/debug/DockClickToggle"
    if [[ ! -x "$bin" ]]; then
        bin="/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle"
    fi
    if [[ ! -x "$bin" ]]; then
        skip "login item commands need built or installed binary"
        return 0
    fi
    local out code
    out="$("$bin" --login-item-status 2>/dev/null)"
    code=$?
    # Note: the plan draft said 0|1, but the implementation prints
    # true|false via printPermissionStatus; assert the real contract.
    if [[ "$code" == "0" ]] && [[ "$out" =~ '^loginItemStatus=(enabled|notRegistered|requiresApproval|notFound|unavailable|unknown)$' ]]; then
        ok "login-item-status reports ($out)"
    else
        fail "login-item-status unexpected: code=$code out=$out"
    fi
    out="$("$bin" --permission-status 2>/dev/null)"
    code=$?
    if [[ "$code" == "0" ]] \
        && printf '%s' "$out" | /usr/bin/grep -q "^accessibilityTrusted=\(true\|false\)$" \
        && printf '%s' "$out" | /usr/bin/grep -q "^inputMonitoringGranted=\(true\|false\)$"; then
        ok "permission-status reports both keys"
    else
        fail "permission-status unexpected: code=$code out=$out"
    fi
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

# ---------- version consistency ----------
# packaging/Info.plist is the single source of truth for the release version.
# Guards version bumps: the built app bundle must carry the packaged version.
check_version_consistency() {
    local packaged
    packaged="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$repo_dir/packaging/Info.plist" 2>/dev/null || echo "")"
    if [[ "$packaged" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
        ok "packaged version is semver ($packaged)"
    else
        fail "packaged version is not semver: '$packaged'"
    fi
    local built="$repo_dir/.build/DockClickToggle.app/Contents/Info.plist"
    if [[ ! -f "$built" ]]; then
        skip "built app version needs ./scripts/build.sh output"
        return 0
    fi
    local built_version built_build packaged_build
    built_version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$built" 2>/dev/null || echo "")"
    if [[ "$built_version" == "$packaged" && -n "$packaged" ]]; then
        ok "built app version matches packaging ($built_version)"
    else
        fail "built app version '$built_version' != packaged '$packaged'"
    fi
    packaged_build="$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$repo_dir/packaging/Info.plist" 2>/dev/null || echo "")"
    built_build="$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$built" 2>/dev/null || echo "")"
    if [[ "$built_build" == "$packaged_build" && -n "$packaged_build" ]]; then
        ok "built app build number matches packaging ($built_build)"
    else
        fail "built app build '$built_build' != packaged '$packaged_build'"
    fi
}

run_unit_tests
check_launch_agent
check_version_consistency
check_supervisor_policy
check_launchd_supervision
check_single_instance
check_login_item_commands
check_diagnose_fixture

if [[ "$failures" -gt 0 ]]; then
    printf 'FAIL: %s check(s) failed\n' "$failures"
    exit 1
fi
printf 'ok: all test layers pass\n'
