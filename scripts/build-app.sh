#!/usr/bin/env bash
# Compila o AudioQC em release e monta build/AudioQC.app (assinatura ad-hoc).
# Requer macOS 14.2+ e Command Line Tools (Swift 5.9+) ou Xcode.
#
#   ./scripts/build-app.sh              → app para este Mac (Intel ou Apple Silicon)
#   ./scripts/build-app.sh --universal  → app para Intel E Apple Silicon (precisa do Xcode)
#   VERSION=0.2.0 ./scripts/build-app.sh   → grava a versão no app
set -euo pipefail
cd "$(dirname "$0")/.."

ARCHS=()
if [ "${1:-}" = "--universal" ]; then ARCHS=(--arch arm64 --arch x86_64); fi

swift build -c release --product AudioQCApp ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)/AudioQCApp"

APP="build/AudioQC.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AudioQC"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# o app oferece instalar o Demucs com este script (aba Instrumentos)
cp scripts/install-demucs.sh "$APP/Contents/Resources/install-demucs.sh"

if [ -n "${VERSION:-}" ]; then
  plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "${BUILD_NUMBER:-1}" "$APP/Contents/Info.plist"
fi

# Assinatura ad-hoc com hardened runtime + entitlement de entrada de áudio.
codesign --force --options runtime --entitlements Resources/AudioQC.entitlements --sign - "$APP"

lipo -archs "$APP/Contents/MacOS/AudioQC" 2>/dev/null | sed 's/^/Arquiteturas: /' || true
echo "Pronto: $APP"
echo "Abra com: open \"$APP\"   (na 1ª captura o macOS pede 'Gravação de áudio do sistema')"
