#!/usr/bin/env bash
set -euo pipefail

MODEL_NAME="${1:-small}"
DEST_DIR="$HOME/Library/Application Support/Transcrita/whisper"
TMP_DIR="/tmp/transcrita-whisper-build"

mkdir -p "$DEST_DIR"
rm -rf "$TMP_DIR"

echo "Clonando whisper.cpp..."
git clone --depth 1 https://github.com/ggerganov/whisper.cpp.git "$TMP_DIR"

cd "$TMP_DIR"
echo "Compilando whisper-cli..."
make -j"$(sysctl -n hw.ncpu)"

if [ -f "$TMP_DIR/build/bin/whisper-cli" ]; then
    cp "$TMP_DIR/build/bin/whisper-cli" "$DEST_DIR/whisper-cli"
elif [ -f "$TMP_DIR/main" ]; then
    cp "$TMP_DIR/main" "$DEST_DIR/whisper-cli"
else
    echo "Binário whisper-cli não encontrado após compilação."
    exit 1
fi
chmod +x "$DEST_DIR/whisper-cli"

echo "Baixando modelo ggml-$MODEL_NAME.bin..."
curl -L "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-$MODEL_NAME.bin" \
    -o "$DEST_DIR/ggml-$MODEL_NAME.bin"

rm -rf "$TMP_DIR"
echo "Whisper Local instalado com sucesso em: $DEST_DIR"
