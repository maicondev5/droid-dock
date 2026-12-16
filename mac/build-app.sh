#!/bin/sh
# Monta mac/build/DroidDock.app (ícone na barra de menu, sem Dock). Uso: ./build-app.sh
# Assina com o certificado local "DroidDock Local" (criado no 1º build) para as permissões ficarem entre builds.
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
# Certificado local fixo: com assinatura ad hoc cada build vira "outro app" para o macOS e perde
# Gravação de Tela e Acessibilidade. Com o mesmo certificado as permissões ficam entre builds.
IDENT="DroidDock Local"
if ! security find-certificate -c "$IDENT" >/dev/null 2>&1; then
    TMP=$(mktemp -d)
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$IDENT" \
        -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
        -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout pass:droiddock
    security import "$TMP/id.p12" -P droiddock -T /usr/bin/codesign >/dev/null
    rm -rf "$TMP"
    echo "certificado '$IDENT' criado no chaveiro (só para assinar o DroidDock nesta máquina)"
fi
codesign --force --sign "$IDENT" "$APP"
echo "pronto: $(pwd)/$APP"
