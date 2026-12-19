#!/usr/bin/env bash
set -euo pipefail

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
TARGET_DIR="$HOME/.local/share/Transcrita"
BIN_LINK="$HOME/.local/bin/transcrita"
DESKTOP_FILE="$HOME/.local/share/applications/transcrita.desktop"

echo "Instalando Transcrita em $TARGET_DIR..."
mkdir -p "$TARGET_DIR" "$HOME/.local/bin" "$HOME/.local/share/applications"
cp -R "$SRC_DIR"/* "$TARGET_DIR/"
chmod +x "$TARGET_DIR/transcrita-desktop"

ln -sf "$TARGET_DIR/transcrita-desktop" "$BIN_LINK"

cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=Transcrita
Comment=Transcrição de reuniões, resumos com IA e NotebookLM
Exec=$TARGET_DIR/transcrita-desktop
Terminal=false
Categories=Office;Utility;
EOF

echo "Transcrita instalado! Você já pode abri-lo pelo menu de aplicativos ou digitando 'transcrita'."
