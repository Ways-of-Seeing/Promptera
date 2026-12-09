#!/bin/bash
set -e

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$DIR"

VERSION="${PROMPTERA_VERSION:-1.2.0}"
VERSION="${VERSION#v}"
BUILD_NUMBER="${PROMPTERA_BUILD:-2}"

echo "🔨 Compilando Promptera $VERSION ($BUILD_NUMBER) em modo Release..."
swift build -c release

APP_DIR="$DIR/build/Promptera.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "📦 Empacotando $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

# Copy binary
cp "$DIR/.build/release/PrompteraApp" "$MACOS_DIR/PrompteraApp"

# SwiftPM resource bundles (localizations, etc.)
for bundle in "$DIR"/.build/release/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$RESOURCES_DIR/"
done

# Sparkle is a dynamic framework; ship it inside the app and add the rpath.
if [ -d "$DIR/.build/release/Sparkle.framework" ]; then
    mkdir -p "$CONTENTS_DIR/Frameworks"
    cp -R "$DIR/.build/release/Sparkle.framework" "$CONTENTS_DIR/Frameworks/"
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/PrompteraApp" 2>/dev/null || true
fi

# App icon (regenerate with: swift scripts/generate_icon.swift Resources)
if [ ! -f "$DIR/Resources/AppIcon.icns" ]; then
    echo "🎨 Gerando ícone..."
    swift "$DIR/scripts/generate_icon.swift" "$DIR/Resources"
fi
cp "$DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

# Write Info.plist
cat << EOF > "$CONTENTS_DIR/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>PrompteraApp</string>
    <key>CFBundleIdentifier</key>
    <string>com.outis.promptera</string>
    <key>CFBundleName</key>
    <string>Promptera</string>
    <key>CFBundleDisplayName</key>
    <string>Promptera</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>SUFeedURL</key>
    <string>https://github.com/Ways-of-Seeing/Promptera/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key>
    <string>nXVGT8+XDRmAze4eZxcLpNGDDsjnPPxSw8apy8m7kSM=</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>
</dict>
</plist>
EOF

# Ad-hoc sign the whole bundle (seals Info.plist + resources; passes codesign --verify)
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "✅ App criado com sucesso em: $APP_DIR"
echo "Para abrir o app no Menu Bar, execute:"
echo "   open \"$APP_DIR\""
