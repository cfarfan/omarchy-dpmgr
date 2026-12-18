#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -eq 0 ]]; then
  echo "Error: Run install.sh as your regular user, not with sudo." >&2
  exit 1
fi

if [[ ${1:-} == "-h" || ${1:-} == "--help" ]]; then
  echo "Usage: ./install.sh"
  echo "Install omarchy-dpmgr (CLI in ~/.local/bin and the Omarchy bar plugin)."
  exit 0
fi

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
PLUGIN_DEST="$CONFIG_HOME/omarchy/plugins/cfarfan.dpmgr"
BIN_DEST="$HOME/.local/bin/omarchy-dpmgr"

for tool in hyprctl jq omarchy-hyprland-monitor-layout omarchy-brightness-display; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Error: $tool not found (omarchy-dpmgr needs Omarchy on Hyprland)." >&2; exit 1; }
done

echo "Installing CLI to $BIN_DEST..."
install -Dm755 "$REPO_DIR/bin/omarchy-dpmgr" "$BIN_DEST"

echo "Installing Omarchy shell plugin to $PLUGIN_DEST..."
UPDATING=false
[[ -d $PLUGIN_DEST ]] && UPDATING=true
mkdir -p "$(dirname "$PLUGIN_DEST")"
rm -rf "$PLUGIN_DEST"
cp -r "$REPO_DIR/plugin/cfarfan.dpmgr" "$PLUGIN_DEST"

if command -v omarchy >/dev/null 2>&1; then
  omarchy plugin validate "$PLUGIN_DEST"
  # The shell takes a moment to notice a new plugin folder.
  omarchy-shell -q shell reloadPlugins || true
  for _ in 1 2 3 4 5; do
    omarchy bar put cfarfan.dpmgr --section right 2>/dev/null && break
    sleep 1
  done

  # A running shell keeps the old widget code, so an update needs a restart
  # (the bar blinks for a moment).
  if [[ $UPDATING == true ]] && command -v omarchy-restart-shell >/dev/null 2>&1; then
    echo "Restarting the Omarchy shell to load the update..."
    omarchy-restart-shell >/dev/null 2>&1 || echo "Could not restart the shell; run omarchy-restart-shell yourself." >&2
  fi
fi

echo "Done! Click the monitors icon in the bar to arrange your displays."
