#!/bin/bash
# Builds TerminaPro and installs it into /Applications (or ~/Applications if that is not writable).
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

destination=/Applications
if [ ! -w "$destination" ]; then
    destination="$HOME/Applications"
    mkdir -p "$destination"
fi

if pgrep -x TerminaPro >/dev/null 2>&1; then
    echo "==> Quitting the running copy"
    pkill -x TerminaPro || true
    sleep 1
fi

echo "==> Installing to $destination/TerminaPro.app"
rm -rf "$destination/TerminaPro.app"
ditto build/TerminaPro.app "$destination/TerminaPro.app"

open "$destination/TerminaPro.app"

cat <<MESSAGE

TerminaPro is installed and running. The sidebar sits on the left edge whenever Terminal is in front.

First run: macOS asks once whether TerminaPro may control Terminal. Click Allow.
MESSAGE
