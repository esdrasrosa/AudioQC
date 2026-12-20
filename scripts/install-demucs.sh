#!/bin/bash
# Instala o Demucs (separação de voz/bateria/baixo/outros) num ambiente Python só do AudioQC.
# Uso: ./scripts/install-demucs.sh        (≈1 GB em ~/.audioqc/venv; pode apagar a pasta para desinstalar)
set -euo pipefail

VENV="$HOME/.audioqc/venv"
ARCH="$(uname -m)"

# Mac Intel: PyTorch para x86_64 parou no 2.2.x e o Demucs 4.1 depende de um pacote sem versão
# para Intel, então usamos Demucs 4.0.1 + torch/torchaudio 2.2.2 (Python 3.9–3.12).
# Apple Silicon: Demucs atual (Python 3.10+).
if [ "$ARCH" = "x86_64" ]; then
  WANT="3.12 3.11 3.10 3.9"
  PKGS=(torch==2.2.2 torchaudio==2.2.2 "numpy<2" soundfile demucs==4.0.1)
else
  WANT="3.12 3.11 3.10 3.13"
  PKGS=(demucs)
fi

PY=""
for v in $WANT; do
  for c in "python$v" "/opt/homebrew/bin/python$v" "/usr/local/bin/python$v"; do
    if command -v "$c" >/dev/null 2>&1; then PY="$(command -v "$c")"; break 2; fi
  done
done
if [ -z "$PY" ] && command -v python3 >/dev/null 2>&1; then
  V="$(python3 -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}")')"
  case " $WANT " in *" $V "*) PY="$(command -v python3)";; esac
fi
if [ -z "$PY" ]; then
  echo "Não achei um Python compatível ($WANT). Instale com:  brew install python@3.11   e rode de novo."
  exit 1
fi
echo "Usando $PY ($("$PY" --version), $ARCH)"

mkdir -p "$HOME/.audioqc"
"$PY" -m venv "$VENV"
"$VENV/bin/python" -m pip install --upgrade pip wheel
"$VENV/bin/python" -m pip install "${PKGS[@]}"

echo "Baixando o modelo htdemucs (~80 MB, só na primeira vez) e testando…"
TMP="$(mktemp -d)"
"$VENV/bin/python" - "$TMP/teste.wav" <<'PY'
import sys, math, wave, struct
fs = 44100
w = wave.open(sys.argv[1], "wb"); w.setnchannels(2); w.setsampwidth(2); w.setframerate(fs)
w.writeframes(b"".join(struct.pack("<hh", v, v) for v in (int(8000 * math.sin(2 * math.pi * 220 * i / fs)) for i in range(fs * 3))))
w.close()
PY
"$VENV/bin/python" -m demucs.separate -n htdemucs --float32 -d cpu -o "$TMP/out" "$TMP/teste.wav" >/dev/null
ls "$TMP/out/htdemucs/teste/"
rm -rf "$TMP"
echo
echo "✅ Demucs pronto em $VENV"
echo "   App: aba Operador/Instrumentos → 'Analisar instrumentos'"
echo "   CLI: swift run -c release audioqc arquivo.wav --stems --operador"
