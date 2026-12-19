#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Transcrita"
SCRATCH_DIR="/tmp/transcrita-build"
BUILD_DIR="$SCRATCH_DIR/release"
APP_BUNDLE="$ROOT_DIR/$APP_NAME.app"

echo "Compilando $APP_NAME em modo release..."
cd "$ROOT_DIR"
swift build -c release --scratch-path "$SCRATCH_DIR"

echo "Empacotando $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>pt_BR</string>
    <key>CFBundleExecutable</key>
    <string>Transcrita</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.transcrita.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Transcrita</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>O Transcrita precisa acessar seu microfone para transcrever sua fala durante as reuniões.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>O Transcrita usa a captura de áudio do sistema para ouvir os outros participantes da reunião.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>O Transcrita usa reconhecimento de fala local para transcrever suas reuniões.</string>
</dict>
</plist>
EOF

echo "Assinando aplicativo (ad-hoc, requisito estável para manter as permissões entre builds)..."
codesign --force --deep --sign - \
    --identifier com.transcrita.app \
    -r='designated => identifier "com.transcrita.app"' \
    "$APP_BUNDLE"

echo "Pronto! Aplicativo gerado em: $APP_BUNDLE"
