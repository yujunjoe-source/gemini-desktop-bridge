#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
xcrun clang -fobjc-arc -fblocks -framework AppKit -framework ApplicationServices ax.m -o gemini-ax
xcrun clang -fobjc-arc -fblocks -framework AppKit -framework ApplicationServices media-export.m -o media-export
xcrun clang -fobjc-arc -framework Foundation -framework PDFKit pdf-extract.m -o pdf-extract
echo "Build OK. Start Terminal manually and run: python3 -B bridge.py probe"
