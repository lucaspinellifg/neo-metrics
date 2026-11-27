#!/bin/zsh
# Compila o Neo Metrics e monta o .app. Uso: ./build.sh [--install]
set -e
cd "$(dirname "$0")"
APP="build/Neo Metrics.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset

swiftc -O -target arm64-apple-macos14.0 -parse-as-library \
  -o "$APP/Contents/MacOS/NeoMetrics" NeoMetrics/Sources/*.swift

swiftc -O NeoMetrics/render-icon.swift -o build/render-icon
build/render-icon icone/neo-metrics-icone.svg build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cp NeoMetrics/Resources/Info.plist "$APP/Contents/Info.plist"
cp NeoMetrics/LICENSE-STATS.txt "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "OK: $APP"

if [[ "$1" == "--install" ]]; then
  pkill -x NeoMetrics 2>/dev/null || true
  rm -rf "/Applications/Neo Metrics.app"
  cp -R "$APP" /Applications/
  open "/Applications/Neo Metrics.app"
  echo "Instalado em /Applications"
fi
