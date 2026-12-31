#!/bin/bash
set -e

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANDROID_DIR="$REPO_DIR/Sources/RoidMooziac"
ADB_DEVICE="${1:-192.168.0.101:38677}"
APK_PATH="$ANDROID_DIR/app/build/outputs/apk/release/app-arm64-v8a-release.apk"

echo "[1/3] Building Android release APK..."
cd "$ANDROID_DIR"
./gradlew :app:assembleRelease --console=plain

if [ ! -f "$APK_PATH" ]; then
    echo "Error: APK not found at $APK_PATH"
    exit 1
fi

echo "[2/3] Installing Android APK to $ADB_DEVICE in background..."
(
    adb connect "$ADB_DEVICE" >/dev/null 2>&1 || true
    adb -s "$ADB_DEVICE" install -r "$APK_PATH"
) &
ADB_PID=$!

echo "[3/3] Building, replacing & launching Mac Mooziac..."
cd "$REPO_DIR"
./build_app.sh

echo "Waiting for ADB install to finish..."
wait "$ADB_PID"

echo "Done! Both Android ($ADB_DEVICE) and Mac (/Applications/Mooziac.app) are updated."
