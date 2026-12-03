#!/bin/bash
# Render figures/*.svg to figures/*.png (1200 px wide) with AppKit's SVG support. macOS only.
set -e
cd "$(dirname "$0")"
swiftc tools/svg2png.swift -o /tmp/svg2png
for f in figures/*.svg; do /tmp/svg2png "$f" "${f%.svg}.png" 1200; done
echo "wrote PNGs next to the SVGs"
