#!/bin/bash
# Publica uma versão nova: sobe o número, compila, troca o app em Aplicativos e reabre.
set -euo pipefail
cd "$(dirname "$0")"

PLIST="Info.plist"
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")
BUILD=$((BUILD + 1))
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.$BUILD" "$PLIST"

./build.sh
./Mosaico.app/Contents/MacOS/Mosaico --selftest

DEST="/Applications/Mosaico.app"
# Encerra a versão que está rodando (só processos chamados exatamente "Mosaico").
for PID in $(pgrep -x Mosaico || true); do kill "$PID" 2>/dev/null || true; done
sleep 1
rm -rf "$DEST"
ditto Mosaico.app "$DEST"
codesign --verify --deep "$DEST"
open "$DEST"
echo "Mosaico 1.$BUILD instalado em $DEST"
