#!/bin/bash
# Compila o Mosaico e monta o Mosaico.app ao lado deste arquivo.
set -euo pipefail
cd "$(dirname "$0")"

APP="Mosaico.app"
# Assinatura fixa: com o certificado do Mosaico nas Chaves, o macOS reconhece cada versão
# nova como o mesmo app (mantém a permissão de Acessibilidade) e o atualizador aceita o pacote.
# Sem o certificado, a compilação é assinada só localmente e não serve para distribuir.
IDENTITY="Mosaico (withpaulo.com)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
swiftc -swift-version 5 -O -o "$APP/Contents/MacOS/Mosaico" Sources/*.swift \
    -framework AppKit -framework Carbon -framework ServiceManagement

if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    codesign --force --sign "$IDENTITY" --identifier local.mosaico.app "$APP"
    echo "Assinado com o certificado $IDENTITY"
else
    codesign --force --sign - "$APP"
    echo "Assinado só localmente (sem o certificado do Mosaico)"
fi
echo "Pronto: $(pwd)/$APP"
