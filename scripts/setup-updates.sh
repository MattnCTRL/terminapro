#!/bin/bash
# Turns on automatic updates for TerminaPro on this Mac. Safe to run again.
#
#   ./scripts/setup-updates.sh builder    the Mac with the Developer ID certificate: builds and publishes
#   ./scripts/setup-updates.sh consumer   any other Mac: installs what the builder publishes
set -euo pipefail
cd "$(dirname "$0")/.."

role="${1:-}"
if [ "$role" != "builder" ] && [ "$role" != "consumer" ]; then
    echo "usage: $0 builder|consumer" >&2
    exit 2
fi

state="$HOME/Library/Application Support/TerminaPro"
label="com.nublear.terminapro.update"
agent="$HOME/Library/LaunchAgents/$label.plist"
mkdir -p "$state/bin" "$HOME/Library/Logs/TerminaPro" "$HOME/Library/LaunchAgents"

echo "$role" > "$state/role"
cp scripts/update.sh "$state/bin/update.sh"
chmod +x "$state/bin/update.sh"

cat > "$agent" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$state/bin/update.sh</string>
    </array>
    <key>StartInterval</key>
    <integer>300</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>StandardErrorPath</key>
    <string>$HOME/Library/Logs/TerminaPro/update.stderr.log</string>
</dict>
</plist>
EOF

domain="gui/$(id -u)"
launchctl bootout "$domain/$label" 2>/dev/null || true
launchctl bootstrap "$domain" "$agent"

echo "Updates are on for this Mac as a $role."
echo "It checks every 5 minutes. Log: ~/Library/Logs/TerminaPro/update.log"
echo "To check right now: launchctl kickstart $domain/$label"
