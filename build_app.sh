#!/bin/bash
set -e

# ==============================================================================
# Mooziac Unified Build & Packaging Pipeline
# Compiles Universal binary, builds .app, packages .dmg & .zip, and installs locally.
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

if [ -f "$SCRIPT_DIR/.env" ]; then
    set -a
    # shellcheck disable=SC1091
    source "$SCRIPT_DIR/.env"
    set +a
fi

APP_VERSION="2.0.1"
APP_BUILD="35"
APP_NAME="Mooziac.app"
APP_BUNDLE_ID="app.mooziac.mac"
APP_COPYRIGHT="Copyright © 2026 ThreeTen. All rights reserved."
APP_DESCRIPTION="Mooziac — Native Music & Video Player for macOS with edge trackpad controls & YouTube WebKit sync."
VOLUME_NAME="Mooziac"
ZIP_NAME="Mooziac.zip"

LAUNCH_AFTER_BUILD=true
INSTALL_LOCALLY=true
KILL_EXISTING=true
REQUIRE_UNIVERSAL=false
FORCE_ADHOC=false

# Parse optional arguments
while [[ "$#" -gt 0 ]]; do
    case $1 in
        --no-launch) LAUNCH_AFTER_BUILD=false; shift ;;
        --no-install) INSTALL_LOCALLY=false; LAUNCH_AFTER_BUILD=false; shift ;;
        --no-kill) KILL_EXISTING=false; shift ;;
        --release-only) INSTALL_LOCALLY=false; LAUNCH_AFTER_BUILD=false; KILL_EXISTING=false; shift ;;
        --require-universal) REQUIRE_UNIVERSAL=true; shift ;;
        --ad-hoc|--no-cert) FORCE_ADHOC=true; shift ;;
        --version) APP_VERSION="$2"; shift 2 ;;
        --build) APP_BUILD="$2"; shift 2 ;;
        *) echo "Unknown option: $1"; exit 1 ;;
    esac
done

DIST_DIR="$SCRIPT_DIR/dist"
STAGING_DIR="$DIST_DIR/staging"
TEMP_DMG="$DIST_DIR/temp.dmg"
FINAL_DMG="$DIST_DIR/Mooziac.dmg"
if [ -w "/Applications" ]; then
    LOCAL_APP_DEST="/Applications/$APP_NAME"
else
    LOCAL_APP_DEST="$HOME/Applications/$APP_NAME"
fi
TARGET_APP="$STAGING_DIR/$APP_NAME"

DMG_COMMENT="Mooziac — macOS Music Player Installer
Version $APP_VERSION (Build $APP_BUILD)
$APP_COPYRIGHT"

echo "=========================================="
echo "      Mooziac All-in-One Build            "
echo "      Version: $APP_VERSION ($APP_BUILD)  "
echo "=========================================="

if [ "$KILL_EXISTING" = true ]; then
    echo "[1/7] Terminating old running processes..."
    killall "Mooziac" 2>/dev/null || true
    pkill -9 -f "Mooziac" 2>/dev/null || true
    sleep 0.5
else
    echo "[1/7] Preserving running processes..."
fi

# Clean previous build artifacts and old build cache
echo "    Clearing old build artifacts and caches..."
rm -rf "$SCRIPT_DIR/.build" "$DIST_DIR"
if [ "$INSTALL_LOCALLY" = true ]; then
    rm -rf "$LOCAL_APP_DEST"
fi
mkdir -p "$DIST_DIR"
mkdir -p "$STAGING_DIR"

# Ensure DMG background exists and is up to date
if [ -f "scripts/generate_dmg_background.swift" ]; then
    echo "    Generating DMG background artwork..."
    swift scripts/generate_dmg_background.swift > /dev/null 2>&1 || true
fi

echo "[2/7] Compiling release binaries..."
UNIVERSAL_BIN="$DIST_DIR/Mooziac_universal"
ARM_SCRATCH="$SCRIPT_DIR/.build/arm64"
INTEL_SCRATCH="$SCRIPT_DIR/.build/x86_64"

echo "    [1/2] Compiling Apple Silicon (arm64)..."
ARM_BUILD_OK=false
if swift build --triple arm64-apple-macosx -c release --product Mooziac --scratch-path "$ARM_SCRATCH"; then
    ARM_BIN_DIR=$(swift build --triple arm64-apple-macosx -c release --product Mooziac --scratch-path "$ARM_SCRATCH" --show-bin-path)
    ARM_BIN="$ARM_BIN_DIR/Mooziac"
    if [ -f "$ARM_BIN" ]; then
        ARM_BUILD_OK=true
    fi
fi

echo "    [2/2] Compiling Intel (x86_64)..."
INTEL_BUILD_OK=false
if swift build --triple x86_64-apple-macosx -c release --product Mooziac --scratch-path "$INTEL_SCRATCH"; then
    INTEL_BIN_DIR=$(swift build --triple x86_64-apple-macosx -c release --product Mooziac --scratch-path "$INTEL_SCRATCH" --show-bin-path)
    INTEL_BIN="$INTEL_BIN_DIR/Mooziac"
    if [ -f "$INTEL_BIN" ]; then
        INTEL_BUILD_OK=true
    fi
fi

if [ "$ARM_BUILD_OK" = true ] && [ "$INTEL_BUILD_OK" = true ]; then
    echo "    Merging arm64 and x86_64 into Universal 2 binary via lipo..."
    if lipo -create -output "$UNIVERSAL_BIN" "$ARM_BIN" "$INTEL_BIN"; then
        BIN_PATH="$UNIVERSAL_BIN"
    else
        echo "Error: lipo merge failed."
        if [ "$REQUIRE_UNIVERSAL" = true ]; then
            exit 1
        fi
        echo "    Falling back to Apple Silicon binary..."
        BIN_PATH="$ARM_BIN"
    fi
else
    if [ "$REQUIRE_UNIVERSAL" = true ]; then
        echo "Error: Universal build required, but arm64 ($ARM_BUILD_OK) or x86_64 ($INTEL_BUILD_OK) failed."
        exit 1
    fi
    if [ "$ARM_BUILD_OK" = true ]; then
        echo "    Intel build unavailable. Using Apple Silicon (arm64) binary..."
        BIN_PATH="$ARM_BIN"
    elif [ "$INTEL_BUILD_OK" = true ]; then
        echo "    Apple Silicon build unavailable. Using Intel (x86_64) binary..."
        BIN_PATH="$INTEL_BIN"
    else
        echo "    Universal build failed. Compiling for native architecture..."
        swift build -c release --product Mooziac
        BIN_DIR=$(swift build -c release --show-bin-path)
        BIN_PATH="$BIN_DIR/Mooziac"
    fi
fi

if [ ! -f "$BIN_PATH" ]; then
    echo "Error: Mooziac binary not found at $BIN_PATH"
    exit 1
fi

echo "    Architectures in binary:"
lipo -info "$BIN_PATH" || true
if [ "$REQUIRE_UNIVERSAL" = true ]; then
    lipo "$BIN_PATH" -verify_arch arm64
    lipo "$BIN_PATH" -verify_arch x86_64
fi

echo "[3/7] Assembling $APP_NAME bundle..."
BUNDLE_DIR="$TARGET_APP/Contents"
MACOS_DIR="$BUNDLE_DIR/MacOS"
RESOURCES_DIR="$BUNDLE_DIR/Resources"

mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/Mooziac"

# Copy runtime assets from Resources/
for asset in AppIcon.icns MOOZIAC_transparent.png launch_transparent.png MOOZIAC.png MenuBarIcon.png MenuBarIcon@2x.png trackpad.html macbook_panel.jpg dmg_background.png Replay/flashback_script.json; do
    if [ -f "Resources/$asset" ]; then
        cp "Resources/$asset" "$RESOURCES_DIR/$(basename "$asset")"
    fi
done

if [ -d "Resources/Extensions" ]; then
    echo "    Bundling Web Extensions (uBlock Origin Lite)..."
    cp -R "Resources/Extensions" "$RESOURCES_DIR/"
fi

if [ -f "/opt/homebrew/bin/yt-dlp" ]; then
    echo "    Bundling yt-dlp from /opt/homebrew/bin/yt-dlp..."
    cp "/opt/homebrew/bin/yt-dlp" "$RESOURCES_DIR/yt-dlp"
    chmod +x "$RESOURCES_DIR/yt-dlp"
elif [ -f "/usr/local/bin/yt-dlp" ]; then
    echo "    Bundling yt-dlp from /usr/local/bin/yt-dlp..."
    cp "/usr/local/bin/yt-dlp" "$RESOURCES_DIR/yt-dlp"
    chmod +x "$RESOURCES_DIR/yt-dlp"
fi

# Create production Info.plist
cat << EOF > "$BUNDLE_DIR/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>Mooziac</string>
    <key>CFBundleIdentifier</key>
    <string>$APP_BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>Mooziac</string>
    <key>CFBundleDisplayName</key>
    <string>Mooziac</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon.icns</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$APP_VERSION</string>
    <key>CFBundleVersion</key>
    <string>$APP_BUILD</string>
    <key>NSHumanReadableCopyright</key>
    <string>$APP_COPYRIGHT</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>CFBundleGetInfoString</key>
    <string>Mooziac $APP_VERSION, $APP_COPYRIGHT</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppSleepDisabled</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>LastFMAPIKey</key>
    <string>${MOOZIAC_LASTFM_API_KEY:-""}</string>
    <key>LastFMSharedSecret</key>
    <string>${MOOZIAC_LASTFM_SECRET:-""}</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>$APP_BUNDLE_ID</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>mooziac</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

chmod +x "$MACOS_DIR/Mooziac"

echo "[4/7] Stripping symbols and code signing with Hardened Runtime..."
strip -x -S "$MACOS_DIR/Mooziac"

ENTITLEMENTS_FLAG=""
if [ -f "Mooziac.entitlements" ]; then
    ENTITLEMENTS_FLAG="--entitlements Mooziac.entitlements"
fi

SIGN_STATUS="Ad-hoc signed (Hardened Runtime)"
SIGNED_WITH_CERT=false

if [ "$FORCE_ADHOC" = false ]; then
    # Only use Developer ID Application for public releases (Apple Development breaks on other users' machines)
    SIGN_IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Developer ID Application/ {print $2}' | head -1)
    if [ -n "$SIGN_IDENTITY" ]; then
        echo "    Attempting to sign with certificate: $SIGN_IDENTITY"
        if codesign --force --deep --options runtime $ENTITLEMENTS_FLAG --sign "$SIGN_IDENTITY" --identifier "$APP_BUNDLE_ID" "$TARGET_APP" 2>/dev/null; then
            SIGN_STATUS="Valid signature ($SIGN_IDENTITY)"
            SIGNED_WITH_CERT=true
        else
            echo "    Certificate signing failed or requires keychain authorization, falling back to ad-hoc..."
        fi
    fi
fi

if [ "$SIGNED_WITH_CERT" = false ]; then
    echo "    Ad-hoc signing with Hardened Runtime..."
    codesign --force --deep --options runtime $ENTITLEMENTS_FLAG --sign - --identifier "$APP_BUNDLE_ID" "$TARGET_APP"
fi

codesign --verify --deep --strict "$TARGET_APP" 2>/dev/null || true

echo "[5/7] Creating ZIP distribution..."
cd "$STAGING_DIR"
rm -f "$DIST_DIR/$ZIP_NAME"
zip -r -y -q "$DIST_DIR/$ZIP_NAME" "$APP_NAME"
cd "$SCRIPT_DIR"

echo "[6/7] Creating styled DMG installer..."
mkdir -p "$STAGING_DIR/.background"
if [ -f "Resources/dmg_background.png" ]; then
    cp "Resources/dmg_background.png" "$STAGING_DIR/.background/dmg_background.png"
fi

if [ -f "Resources/AppIcon.icns" ]; then
    cp "Resources/AppIcon.icns" "$STAGING_DIR/.VolumeIcon.icns"
fi

rm -f "$STAGING_DIR/Applications"
ln -s /Applications "$STAGING_DIR/Applications"

# Create temporary read-write DMG
rm -f "$TEMP_DMG" "$FINAL_DMG"
echo "    Creating temporary disk image..."
hdiutil create -srcfolder "$STAGING_DIR" -volname "$VOLUME_NAME" -fs HFS+ -fsargs "-c c=64,a=16,e=16" -format UDRW -size 150m "$TEMP_DMG" > /dev/null

hdiutil detach "/Volumes/$VOLUME_NAME" -force 2>/dev/null || true
DEVICE=$(hdiutil attach -readwrite -noverify -noautoopen "$TEMP_DMG" | grep -E '/Volumes/' | awk '{print $1}')
sleep 1

# Apply AppleScript Finder layout & styling when GUI Finder is active
if pgrep -x "Finder" >/dev/null 2>&1; then
    echo "    Applying Finder window layout & background styling..."
    osascript << EOF || true
tell application "Finder"
    tell disk "$VOLUME_NAME"
        open
        delay 1
        set current view of container window to icon view
        try
            set toolbar visible of container window to false
        end try
        try
            set statusbar visible of container window to false
        end try
        try
            set pathbar visible of container window to false
        end try
        set the bounds of container window to {360, 140, 1040, 652}
        
        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 120
        set text size of theViewOptions to 12
        set label position of theViewOptions to bottom
        set background picture of theViewOptions to file ".background:dmg_background.png"
        
        set position of item "$APP_NAME" to {180, 135}
        set position of item "Applications" to {500, 135}
        
        update without registering applications
        delay 2
    end tell
end tell
EOF
else
    echo "    Headless environment detected; skipping Finder AppleScript styling..."
fi

# Set volume icon and hidden attributes
if [ -f "Resources/AppIcon.icns" ]; then
    cp "Resources/AppIcon.icns" "/Volumes/$VOLUME_NAME/.VolumeIcon.icns" 2>/dev/null || true
    SetFile -c icnC "/Volumes/$VOLUME_NAME/.VolumeIcon.icns" 2>/dev/null || true
    SetFile -a C "/Volumes/$VOLUME_NAME" 2>/dev/null || true
    SetFile -a V "/Volumes/$VOLUME_NAME/.VolumeIcon.icns" 2>/dev/null || true
fi

if [ -d "/Volumes/$VOLUME_NAME/.background" ]; then
    SetFile -a V "/Volumes/$VOLUME_NAME/.background" 2>/dev/null || true
fi

if pgrep -x "Finder" >/dev/null 2>&1; then
    # Close window before unmounting so Finder writes .DS_Store cleanly
    osascript -e "tell application \"Finder\" to close (every window whose name is \"$VOLUME_NAME\")" 2>/dev/null || true
fi

sync
sleep 2
sync

if [ -n "$DEVICE" ]; then
    hdiutil detach "$DEVICE" -force > /dev/null 2>&1 || hdiutil detach "/Volumes/$VOLUME_NAME" -force > /dev/null 2>&1 || true
else
    hdiutil detach "/Volumes/$VOLUME_NAME" -force > /dev/null 2>&1 || true
fi
sleep 1

# Convert to final compressed read-only DMG
echo "    Compressing final release DMG (UDZO level 9)..."
hdiutil convert "$TEMP_DMG" -format UDZO -imagekey zlib-level=9 -o "$FINAL_DMG" > /dev/null
rm -f "$TEMP_DMG"

# Apply DMG file cover icon
if [ -f "Resources/AppIcon.icns" ]; then
    swift -e "import AppKit; if let img = NSImage(byReferencingFile: \"Resources/AppIcon.icns\") { NSWorkspace.shared.setIcon(img, forFile: \"$FINAL_DMG\", options: []) }" 2>/dev/null || true
fi

if [ "$INSTALL_LOCALLY" = true ]; then
    echo "[7/7] Installing to $LOCAL_APP_DEST & Launching..."
    rm -rf "$HOME/Applications/$APP_NAME" "/Applications/$APP_NAME" 2>/dev/null || true
    cp -R "$TARGET_APP" "$LOCAL_APP_DEST"

    if [ "$LAUNCH_AFTER_BUILD" = true ]; then
        echo "    Launching $LOCAL_APP_DEST..."
        open "$LOCAL_APP_DEST"
    fi
else
    echo "[7/7] Skipping local installation & launch (--release-only / --no-install)..."
fi

DMG_SIZE=$(du -h "$FINAL_DMG" | cut -f1 | tr -d ' ')
ZIP_SIZE=$(du -h "$DIST_DIR/$ZIP_NAME" | cut -f1 | tr -d ' ')

echo ""
echo "=========================================="
echo "  Mooziac Build Complete"
echo "=========================================="
echo "  • Version:        $APP_VERSION (Build $APP_BUILD)"
echo "  • Bundle ID:      $APP_BUNDLE_ID"
echo "  • Code Signing:   $SIGN_STATUS"
echo "  • Local App:      $LOCAL_APP_DEST"
echo "  • DMG Installer:  $FINAL_DMG ($DMG_SIZE)"
echo "  • ZIP Archive:    $DIST_DIR/$ZIP_NAME ($ZIP_SIZE)"
echo "=========================================="
