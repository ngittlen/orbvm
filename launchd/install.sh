#!/usr/bin/env bash
#
# launchd/install.sh — install (or reinstall) the macOS LaunchAgent that keeps
# the orbvm dashboard running and exposed on your tailnet across logins/reboots.
#
# Installs by symlinking the repo's plist into ~/Library/LaunchAgents, so edits
# to the tracked plist take effect on the next (re)load. Idempotent.
#
# Uninstall:  launchctl bootout gui/$(id -u)/com.ngittlen.orbvm-dashboard
#             rm ~/Library/LaunchAgents/com.ngittlen.orbvm-dashboard.plist
#
set -euo pipefail

LABEL="com.ngittlen.orbvm-dashboard"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="$SCRIPT_DIR/$LABEL.plist"
DEST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

info() { printf '\033[36m==>\033[0m %s\n' "$*"; }

[ -f "$SRC" ] || { echo "missing $SRC" >&2; exit 1; }
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"

# Free port 8099 if a dashboard is already running outside launchd (e.g. a
# manual ./start-dashboard.sh), so the agent can bind it.
if pid="$(lsof -tiTCP:8099 -sTCP:LISTEN 2>/dev/null)"; then
  info "Stopping existing dashboard on :8099 (pid $pid)"
  kill $pid 2>/dev/null || true
  sleep 1
fi

info "Linking $DEST -> $SRC"
ln -sf "$SRC" "$DEST"

# Reload: bootout any existing instance, then bootstrap + enable the fresh one.
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
launchctl bootstrap "$DOMAIN" "$DEST"
launchctl enable "$DOMAIN/$LABEL"
launchctl kickstart -k "$DOMAIN/$LABEL" 2>/dev/null || true

info "Installed. Status:"
launchctl print "$DOMAIN/$LABEL" 2>/dev/null | grep -E '^\s*(state|pid) =' || true
info "Logs: ~/Library/Logs/orbvm-dashboard.log"
