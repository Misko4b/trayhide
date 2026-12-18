#!/usr/bin/env bash
set -euo pipefail

APP_DST="/Applications/TrayHide.app"
PLIST_PATH="$HOME/Library/LaunchAgents/com.trayhide.app.plist"
LABEL="com.trayhide.app"

echo "Stopping TrayHide..."
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -x TrayHide 2>/dev/null || true

echo "Removing LaunchAgent and /Applications/TrayHide.app..."
rm -f "$PLIST_PATH"
rm -rf "$APP_DST"

echo "Done. Config (if any) kept at ~/Library/Application Support/TrayHide/config.json"
