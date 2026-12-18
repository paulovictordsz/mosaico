#!/bin/bash
# Empacota o Mosaico.app já compilado para distribuição:
#   dist/Mosaico.dmg          instalador (arrastar para Aplicativos)
#   dist/Mosaico-<versão>.zip pacote que o app baixa ao se atualizar
#   mosaico.json              manifesto que o app consulta para saber se há versão nova
# Uso: ./release.sh ["novidades desta versão"]
set -euo pipefail
cd "$(dirname "$0")"

REPO="paulovictordsz/mosaico"
NOTES="${1:-}"
PLIST="Mosaico.app/Contents/Info.plist"
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")
ZIP="Mosaico-$VERSION.zip"

codesign --verify --deep --strict Mosaico.app
rm -rf dist && mkdir -p dist/dmg
ditto -c -k --keepParent Mosaico.app "dist/$ZIP"

ditto Mosaico.app dist/dmg/Mosaico.app
ln -s /Applications dist/dmg/Aplicativos
hdiutil create -quiet -volname "Mosaico" -srcfolder dist/dmg -fs HFS+ -format UDZO -ov dist/Mosaico.dmg
rm -rf dist/dmg

BUILD="$BUILD" VERSION="$VERSION" NOTES="$NOTES" \
URL="https://github.com/$REPO/releases/download/v$VERSION/$ZIP" python3 - > mosaico.json <<'PY'
import json, os
print(json.dumps({"build": int(os.environ["BUILD"]), "version": os.environ["VERSION"],
                  "url": os.environ["URL"], "notes": os.environ["NOTES"]}, ensure_ascii=False, indent=2))
PY
echo "Versão $VERSION (build $BUILD): dist/Mosaico.dmg, dist/$ZIP e mosaico.json"
