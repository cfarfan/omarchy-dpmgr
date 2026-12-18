#!/usr/bin/env bash
set -euo pipefail

# Optional: `omarchy plugin add` is all the widget needs. This script puts the
# omarchy-dpmgr command on your PATH and, run from a separate clone, copies the
# plugin into place.

if [[ $EUID -eq 0 ]]; then
  echo "Error: Run install.sh as your regular user, not with sudo." >&2
  exit 1
fi

if [[ ${1:-} == "-h" || ${1:-} == "--help" ]]; then
  echo "Usage: ./install.sh"
  echo "Put omarchy-dpmgr on your PATH and, from a clone, install the Omarchy bar plugin."
  exit 0
fi

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
PLUGIN_DEST="$CONFIG_HOME/omarchy/plugins/cfarfan.dpmgr"
BIN_DEST="$HOME/.local/bin/omarchy-dpmgr"

for tool in hyprctl jq omarchy-hyprland-monitor-layout omarchy-brightness-display; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Error: $tool not found (omarchy-dpmgr needs Omarchy on Hyprland)." >&2; exit 1; }
done

PLUGIN_REPLACED=false
if [[ "$(realpath -m "$REPO_DIR")" == "$(realpath -m "$PLUGIN_DEST")" ]]; then
  echo "Omarchy shell plugin already in place at $PLUGIN_DEST."
elif [[ -d "$PLUGIN_DEST/.git" ]]; then
  # A checkout made by `omarchy plugin add` is not ours to overwrite.
  echo "Leaving the git-managed plugin at $PLUGIN_DEST alone (update it with: omarchy plugin update cfarfan.dpmgr)."
else
  echo "Installing Omarchy shell plugin to $PLUGIN_DEST..."
  [[ -d "$PLUGIN_DEST" ]] && PLUGIN_REPLACED=true
  rm -rf "$PLUGIN_DEST"
  mkdir -p "$PLUGIN_DEST"
  cp -r "$REPO_DIR/manifest.json" "$REPO_DIR/BarWidget.qml" "$REPO_DIR/i18n" "$REPO_DIR/bin" "$PLUGIN_DEST/"
fi

# A link, so the command always matches the installed plugin.
echo "Linking $BIN_DEST to the plugin's CLI..."
mkdir -p "$(dirname "$BIN_DEST")"
ln -sfn "$PLUGIN_DEST/bin/omarchy-dpmgr" "$BIN_DEST"

if command -v omarchy >/dev/null 2>&1; then
  omarchy plugin validate "$PLUGIN_DEST"
  # The shell takes a moment to notice a new plugin folder.
  omarchy-shell -q shell rescanPlugins || true
  for _ in 1 2 3 4 5; do
    omarchy bar put cfarfan.dpmgr --section right 2>/dev/null && break
    sleep 1
  done

  # A running shell keeps the widget code it already loaded, so a replaced
  # plugin needs a shell restart (the bar blinks for a moment).
  if [[ "$PLUGIN_REPLACED" == true ]] && command -v omarchy-restart-shell >/dev/null 2>&1; then
    echo "Restarting the Omarchy shell to load the updated widget..."
    omarchy-restart-shell >/dev/null 2>&1 || echo "Could not restart the shell; run omarchy-restart-shell yourself." >&2
  fi
fi

echo "Done! Click the monitors icon in the bar to arrange your displays."
