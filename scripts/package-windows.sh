#!/usr/bin/env bash
# Empacota o AudioQC para Windows (roda no Git Bash do Windows, no CI).
# Saída: build/AudioQC-<versão>-Windows.zip com AudioQC.exe, as DLLs do Swift e do Visual C++,
# o instalador do Demucs e o LEIA-ME.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-dev}"

swift build -c release --product AudioQCWin
BIN="$(swift build -c release --show-bin-path)"
OUT="build/AudioQC-Windows"
rm -rf "$OUT"; mkdir -p "$OUT"
cp "$BIN/AudioQCWin.exe" "$OUT/AudioQC.exe"

# DLLs do runtime do Swift (Foundation, Dispatch, ICU…): ficam ao lado do .exe
core="$(where swiftCore.dll 2>/dev/null | head -1 | tr -d '\r' || true)"
if [ -z "$core" ]; then
  for root in "$LOCALAPPDATA/Programs/Swift" "/c/Program Files/Swift" "/c/Library"; do
    [ -d "$root" ] && core="$(find "$root" -name swiftCore.dll -path '*usr/bin*' 2>/dev/null | head -1)" && [ -n "$core" ] && break
  done
fi
[ -n "$core" ] || { echo "::error::não achei swiftCore.dll (runtime do Swift)"; exit 1; }
RT="$(dirname "$(cygpath -u "$core")")"
echo "Runtime do Swift: $RT"
cp "$RT"/*.dll "$OUT/"
# Visual C++ (normalmente já está no Windows; levamos junto por garantia)
for f in vcruntime140.dll vcruntime140_1.dll msvcp140.dll; do
  [ -f "/c/Windows/System32/$f" ] && cp "/c/Windows/System32/$f" "$OUT/" || true
done

cp scripts/install-demucs.ps1 "$OUT/instalar-demucs.ps1"
sed 's/$/\r/' docs/LEIA-ME-WINDOWS.txt > "$OUT/LEIA-ME.txt"     # quebras de linha do Windows
cp LICENSE "$OUT/LICENSE.txt"; cp NOTICE "$OUT/NOTICE.txt"

ls -la "$OUT"
(cd build && 7z a -tzip "AudioQC-$VERSION-Windows.zip" AudioQC-Windows > /dev/null)
ls -la "build/AudioQC-$VERSION-Windows.zip"
