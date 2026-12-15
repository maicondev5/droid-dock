#!/bin/sh
# Monta mac/build/DroidDock.app (ícone na barra de menu, sem Dock). Uso: ./build-app.sh
# Assinatura ad hoc: a cada build novo o macOS pode pedir de novo Gravação de Tela e Acessibilidade.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/DroidDock.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/droiddock "$APP/Contents/MacOS/droiddock"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>DroidDock</string>
    <key>CFBundleIdentifier</key><string>app.droiddock.mac</string>
    <key>CFBundleExecutable</key><string>droiddock</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.4</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>O DroidDock recebe o celular Android pelo Wi-Fi para usá-lo como segunda tela.</string>
    <key>NSBonjourServices</key><array><string>_droiddock._tcp</string></array>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "pronto: $(pwd)/$APP"
