#!/bin/zsh
# Blocking supervisor launcher for DockClickToggle (event-driven keepalive).
#
# launchd runs this script as a long-lived job. It stops any previous app
# instance, stamps status.json as STARTING, launches the app with
# /usr/bin/open -W -g (LaunchServices path, preserves TCC trust), and blocks
# until the app exits. The launcher exit code follows the final state:
# STOPPED or FAIL -> 0 (stay down), anything else -> 1 (launchd restarts,
# subject to ThrottleInterval).
set -eu

app_path="${DOCK_CLICK_TOGGLE_APP_PATH:-}"
process_name="${DOCK_CLICK_TOGGLE_PROCESS_NAME:-DockClickToggle}"

if [[ -z "$app_path" ]]; then
    script_dir="$(cd "$(dirname "$0")" && pwd)"
    if [[ "$script_dir" == */Contents/Resources ]]; then
        app_path="$(cd "$script_dir/../.." && pwd)"
    fi
fi

if [[ -z "$app_path" ]]; then
    app_path="/Applications/DockClickToggle.app"
fi

support_dir="$HOME/Library/Application Support/DockClickToggle"
status_file="$support_dir/status.json"

mkdir -p "$support_dir"

write_state() {
    local state="$1"
    if [[ -f "$status_file" ]]; then
        /usr/bin/plutil -replace state -string "$state" "$status_file" 2>/dev/null || true
    else
        /usr/bin/plutil -create xml1 "$status_file" 2>/dev/null || true
        /usr/bin/plutil -replace state -string "$state" "$status_file" 2>/dev/null || true
    fi
}

read_state() {
    /usr/bin/plutil -extract state raw -o - "$status_file" 2>/dev/null || echo "unknown"
}

# Stop the previous instance: SIGTERM, wait up to ~3s, then SIGKILL.
stop_previous() {
    local pid
    pid="$(/usr/bin/pgrep -x "$process_name" | /usr/bin/head -n 1 || true)"
    [[ -n "$pid" ]] || return 0
    /bin/kill -TERM "$pid" 2>/dev/null || true
    local i
    for i in {1..15}; do
        /usr/bin/pgrep -x "$process_name" >/dev/null 2>&1 || return 0
        sleep 0.2
    done
    /usr/bin/pkill -9 -x "$process_name" 2>/dev/null || true
}

open_pid=""

cleanup() {
    # launchctl bootout lands here: stop the LaunchServices-started app
    # (it is not our child, so plain exit would orphan it) and the open wait.
    /usr/bin/pkill -x "$process_name" 2>/dev/null || true
    if [[ -n "${open_pid:-}" ]]; then
        /bin/kill "$open_pid" 2>/dev/null || true
    fi
}
trap cleanup TERM INT

if [[ ! -d "$app_path" ]]; then
    echo "DockClickToggle app not found: $app_path" >&2
    exit 1
fi

stop_previous

write_state "STARTING"

/usr/bin/open -W -g "$app_path" &
open_pid=$!
wait "$open_pid" || true
open_pid=""

final_state="$(read_state)"
echo "DockClickToggle: app exited, state=$final_state" >&2

case "$final_state" in
    STOPPED|FAIL)
        exit 0
        ;;
    *)
        exit 1
        ;;
esac
