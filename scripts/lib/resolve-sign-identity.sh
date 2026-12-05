#!/bin/zsh
# Prints the code-signing identity to use: $SIGN_IDENTITY when set,
# the local stable identity when present, or "-" (ad-hoc) as fallback.
set -eu

default_local_sign_identity="DockClickToggle Local Code Signing"
if [[ -n "${SIGN_IDENTITY+x}" ]]; then
    printf '%s\n' "$SIGN_IDENTITY"
elif /usr/bin/security find-identity -v -p codesigning 2>/dev/null |
    /usr/bin/grep -F "\"$default_local_sign_identity\"" >/dev/null; then
    printf '%s\n' "$default_local_sign_identity"
else
    printf '%s\n' "-"
fi
