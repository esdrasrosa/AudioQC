#!/usr/bin/env bash
# Compila o AudioQC em release e monta build/AudioQC.app (assinatura ad-hoc).
# Requer macOS 14.2+ e Xcode 15.2+ (ou Command Line Tools com Swift 5.9+).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product AudioQCApp
BIN="$(swift build -c release --show-bin-path)/AudioQCApp"

APP="build/AudioQC.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AudioQC"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Assinatura ad-hoc com hardened runtime + entitlement de entrada de áudio.
codesign --force --options runtime --entitlements Resources/AudioQC.entitlements --sign - "$APP"

echo "Pronto: $APP"
echo "Abra com: open \"$APP\"   (na 1ª captura o macOS pede 'Gravação de áudio do sistema')"
