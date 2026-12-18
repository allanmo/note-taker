#!/bin/bash
# Compila o Note Taker em Release e instala em /Applications.
set -euo pipefail
cd "$(dirname "$0")"
DD="$HOME/.cache/note-taker-dd"
xcodebuild -project NoteTaker.xcodeproj -scheme NoteTaker -configuration Release \
  -derivedDataPath "$DD" -quiet build
rm -rf "/Applications/NoteTaker.app"
cp -R "$DD/Build/Products/Release/NoteTaker.app" /Applications/
echo "✅ Instalado em /Applications/NoteTaker.app"
open /Applications/NoteTaker.app
