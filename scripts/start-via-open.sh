#!/bin/zsh
set -eu

script_dir="$(cd "$(dirname "$0")" && pwd)"
app_path="${DOCK_CLICK_TOGGLE_APP_PATH:-}"

if [[ -z "$app_path" && "$script_dir" == */Contents/Resources ]]; then
    app_path="$(cd "$script_dir/../.." && pwd)"
fi

if [[ -z "$app_path" ]]; then
    app_path="/Applications/DockClickToggle.app"
fi

support_dir="$HOME/Library/Application Support/DockClickToggle"
status_file="$support_dir/status.json"

is_healthy() {
    local pid="$1"
    local state status_pid last_updated now age

    [[ -f "$status_file" ]] || return 1

    state="$(/usr/bin/plutil -extract state raw -o - "$status_file" 2>/dev/null || true)"
    [[ "$state" == "OK" ]] || return 1

    status_pid="$(/usr/bin/plutil -extract pid raw -o - "$status_file" 2>/dev/null || true)"
    [[ "$status_pid" == "$pid" ]] || return 1

    last_updated="$(/usr/bin/plutil -extract lastUpdatedUnix raw -o - "$status_file" 2>/dev/null || true)"
    [[ "$last_updated" == <-> ]] || return 1

    now="$(/bin/date +%s)"
    age=$((now - last_updated))
    (( age >= 0 && age <= 120 ))
}

pid="$(/usr/bin/pgrep -x DockClickToggle | /usr/bin/head -n 1 || true)"

if [[ -n "$pid" ]]; then
    if is_healthy "$pid"; then
        exit 0
    fi

    /usr/bin/pkill -x DockClickToggle 2>/dev/null || true
    sleep 1
fi

if [[ ! -d "$app_path" ]]; then
    echo "DockClickToggle app not found: $app_path" >&2
    exit 1
fi

exec /usr/bin/open -gj "$app_path"
