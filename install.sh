#!/usr/bin/env bash
set -euo pipefail

# Gemini Desktop Bridge — Interactive One-Command Installer (macOS)
# Installs to ~/.local/share/gemini-desktop-bridge (avoids macOS ~/Documents TCC restrictions)

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: Gemini Desktop Bridge currently requires macOS (Apple Accessibility driver)."
  exit 1
fi

if ! command -v xcrun >/dev/null 2>&1 || ! xcrun --find clang >/dev/null 2>&1; then
  echo "Error: Xcode Command Line Tools are required. Run: xcode-select --install"
  exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "Error: Python 3.9+ is required."
  exit 1
fi

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
INSTALL_DIR="${GEMINI_BRIDGE_INSTALL_DIR:-$HOME/.local/share/gemini-desktop-bridge}"
PLIST_PATH="$HOME/Library/LaunchAgents/com.gemini-desktop-bridge.worker.plist"

echo "==> 1/6 Installing Gemini Desktop Bridge to: $INSTALL_DIR"
mkdir -p "$INSTALL_DIR/launchd"
for f in bridge.py ax.m media-export.m pdf-extract.m build.sh test_bridge.py uninstall.sh; do
  cp "$SRC_DIR/$f" "$INSTALL_DIR/$f"
done
cp "$SRC_DIR/launchd/com.gemini-desktop-bridge.plist.template" "$INSTALL_DIR/launchd/"
chmod +x "$INSTALL_DIR/build.sh" "$INSTALL_DIR/uninstall.sh"

echo "==> 2/6 Compiling native macOS helpers (gemini-ax, media-export, pdf-extract)..."
(cd "$INSTALL_DIR" && ./build.sh)

echo "==> 3/6 Running unit tests..."
(cd "$INSTALL_DIR" && python3 -B test_bridge.py)

echo "==> 4/6 Generating LaunchAgent background service..."
mkdir -p "$HOME/Library/LaunchAgents"
sed "s|__INSTALL_DIR__|$INSTALL_DIR|g" \
  "$INSTALL_DIR/launchd/com.gemini-desktop-bridge.plist.template" > "$PLIST_PATH"

echo ""
echo "==> 5/6 Accessibility Permission Setup (one-time, takes 15 seconds)"
echo "    1. macOS System Settings -> Privacy & Security -> Accessibility will open."
echo "    2. Finder will open $INSTALL_DIR."
echo "    3. Drag BOTH 'gemini-ax' AND 'media-export' into the Accessibility list and enable them."
echo "       (gemini-ax drives text/research/PDF/codebase; media-export exports generated PNG images.)"
echo "    4. Make sure the official Gemini Desktop app is open and signed in."
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" || true
open "$INSTALL_DIR" || true

read -r -p "Press Enter after enabling gemini-ax & media-export in Accessibility (or Ctrl+C to finish later)... "

echo "==> 6/6 Starting LaunchAgent background worker & registering MCP..."
launchctl unload "$PLIST_PATH" 2>/dev/null || true
launchctl load -w "$PLIST_PATH"
sleep 2

if command -v agy >/dev/null 2>&1; then
  agy mcp remove gemini-desktop >/dev/null 2>&1 || true
  agy mcp add gemini-desktop -- /usr/bin/python3 -B "$INSTALL_DIR/bridge.py" mcp
  echo "    [OK] Registered in Antigravity (restart Antigravity once to refresh MCP)."
fi

if command -v codex >/dev/null 2>&1; then
  echo "    [Tip] Codex CLI detected. Register with:"
  echo "          codex mcp add gemini-desktop -- /usr/bin/python3 -B $INSTALL_DIR/bridge.py mcp"
fi

echo ""
echo "==> Running doctor check..."
python3 -B "$INSTALL_DIR/bridge.py" doctor || true

echo ""
echo "==================================================================="
echo "Install complete! Generic MCP stdio command for any client:"
echo "  /usr/bin/python3 -B $INSTALL_DIR/bridge.py mcp"
echo ""
echo "Pro tip: Keep Gemini Desktop open in macOS Space 2 (not minimized)"
echo "for silent, zero-distraction background execution."
echo "To uninstall anytime: $INSTALL_DIR/uninstall.sh"
echo "==================================================================="
