#!/bin/zsh
# Drives the real launcher view offscreen on a virtual clock (no window on screen, no focus
# change, no screen recording) and writes frames at 1920 x 1080 to the given folder.
# Usage: scripts/headless-check.sh [out-dir] [width height]
set -e
cd "$(dirname "$0")/.."
swift build -q
.build/debug/VitaLauncher --headless "${1:-build/headless}" ${2:-1920} ${3:-1080}
