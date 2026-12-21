#!/usr/bin/env bash
set -euo pipefail

# Gemini Desktop Bridge — Clean Uninstaller (macOS)

INSTALL_DIR="${GEMINI_BRIDGE_INSTALL_DIR:-$HOME/.local/share/gemini-desktop-bridge}"
PLIST_PATH="$HOME/Library/LaunchAgents/com.gemini-desktop-bridge.worker.plist"

echo "==> Stopping and removing LaunchAgent..."
if [[ -f "$PLIST_PATH" ]]; then
  launchctl unload "$PLIST_PATH" 2>/dev/null || true
  rm -f "$PLIST_PATH"
  echo "    Removed $PLIST_PATH"
else
  echo "    LaunchAgent plist not found (already removed)."
fi

if command -v agy >/dev/null 2>&1; then
  agy mcp remove gemini-desktop >/dev/null 2>&1 && echo "    Removed gemini-desktop from Antigravity MCP." || true
fi

read -r -p "Delete installed files and local queue at $INSTALL_DIR? [y/N] " ans
if [[ "${ans:-N}" =~ ^[Yy]$ ]]; then
  rm -rf "$INSTALL_DIR"
  echo "    Removed $INSTALL_DIR"
else
  echo "    Kept $INSTALL_DIR (you can delete it manually anytime)."
fi

echo ""
echo "Uninstall complete."
echo "Optional: Remove 'gemini-ax' and 'media-export' in System Settings -> Privacy & Security -> Accessibility."
