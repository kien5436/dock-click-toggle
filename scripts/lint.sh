#!/bin/zsh
set -eu

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"

if ! command -v swift-format >/dev/null 2>&1; then
    echo "lint: swift-format not found. Install with: brew install swift-format" >&2
    exit 2
fi

if [[ "${1:-}" == "--fix" ]]; then
    /usr/bin/env swift-format format -i --recursive \
        "$repo_dir/Package.swift" \
        "$repo_dir/Sources" \
        "$repo_dir/Tests" \
        "$repo_dir/scripts/render-icon.swift"
    echo "lint: formatted"
else
    /usr/bin/env swift-format lint --recursive \
        --strict \
        "$repo_dir/Package.swift" \
        "$repo_dir/Sources" \
        "$repo_dir/Tests" \
        "$repo_dir/scripts/render-icon.swift"
    echo "lint: clean"
fi
