#!/bin/bash
# Keeps TerminaPro in the Dock, so there is an icon to click after a restart. Safe to run twice.
# The Dock sometimes writes its own copy of the settings back as it restarts, dropping the
# new entry, so this checks afterwards and tries again.
set -euo pipefail
app="${1:-/Applications/TerminaPro.app}"

pinned() { defaults read com.apple.dock persistent-apps 2>/dev/null | grep -q '"file-label" = TerminaPro;'; }

if pinned; then
    echo "TerminaPro is already in the Dock"
    exit 0
fi
for attempt in 1 2 3 4; do
    defaults write com.apple.dock persistent-apps -array-add "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>file://$app/</string><key>_CFURLStringType</key><integer>15</integer></dict><key>file-label</key><string>TerminaPro</string><key>bundle-identifier</key><string>com.nublear.terminapro</string><key>file-type</key><integer>41</integer></dict><key>tile-type</key><string>file-tile</string></dict>"
    sleep 1
    killall Dock
    sleep 4
    if pinned; then
        echo "Added TerminaPro to the Dock (attempt $attempt)"
        exit 0
    fi
done
echo "Could not add TerminaPro to the Dock. Drag it there from /Applications." >&2
exit 1
