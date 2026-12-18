#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DESKTOP_DIR="${HOME}/Desktop"
MODE="${1:-release}"
VPS_HOST="root@13.55.114.219"
VPS_KEY="${HOME}/.ssh/id_ed25519_signing"
VPS_DIR="/var/www/mooziac-beta"
VPS_BASE_URL="http://13.55.114.219/beta"
VERSION_FILE="${ROOT_DIR}/.beta-version"

cd "$ROOT_DIR"
chmod +x ./gradlew

zip_source() {
  echo "==> Creating clean source zip on Desktop..."
  rm -f "${DESKTOP_DIR}/mooziac-android.zip"
  (
    cd "$(dirname "$ROOT_DIR")"
    zip -rq "${DESKTOP_DIR}/mooziac-android.zip" "$(basename "$ROOT_DIR")" \
      -x "$(basename "$ROOT_DIR")/.gradle/*" \
         "$(basename "$ROOT_DIR")/.kotlin/*" \
         "$(basename "$ROOT_DIR")/app/build/*" \
         "$(basename "$ROOT_DIR")/core-innertube/build/*" \
         "$(basename "$ROOT_DIR")/core-lyrics/build/*" \
         "$(basename "$ROOT_DIR")/build/*" \
         "*.DS_Store"
  )
  ls -lh "${DESKTOP_DIR}/mooziac-android.zip"
}

# Pin the public certificate used for 0.0.9. A regenerated debug keystore
# would otherwise produce APKs that cannot replace existing installations.
verify_release_apks() {
  local expected_signer="e3523fdca892eb0c4a1e232cd2348b9a6fc91cd42053bd6e0719dcb66bc4b86d"
  local sdk tools="" dir apk signer package
  sdk="$(sed -n 's/^sdk.dir=//p' local.properties 2>/dev/null || true)"
  sdk="${sdk:-${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}}"
  for dir in "$sdk"/build-tools/*; do
    if [[ -x "$dir/apksigner" && -x "$dir/aapt" ]]; then tools="$dir"; fi
  done
  if [[ -z "$tools" ]]; then
    echo "Cannot validate release APKs. Check your Android SDK build-tools." >&2
    return 1
  fi
  for apk in "$@"; do
    signer="$("$tools/apksigner" verify --print-certs "$apk" | awk '/^Signer #[0-9]+ certificate SHA-256 digest:/ {print $NF}')" || return 1
    package="$("$tools/aapt" dump badging "$apk" | sed -n '/^package: /p')" || return 1
    if [[ "$signer" != "$expected_signer" ]]; then
      echo "Signing key changed for $apk. Restore the original keystore before publishing." >&2
      return 1
    fi
    if [[ "$package" != "package: name='app.mooziac.android' versionCode='$VERSION_CODE' versionName='$VERSION_NAME' "* ]]; then
      echo "Unexpected package or version in $apk. Stopping before publication." >&2
      return 1
    fi
  done
}

install_and_launch() {
  if [[ "${SKIP_ADB:-0}" == "1" ]]; then
    echo "==> SKIP_ADB=1 set. Skipping ADB install."
    return 0
  fi
  local apk_path="$1"
  local pkg_id="$2"
  local device
  device="$(adb devices | awk 'NR>1 && $2=="device" {print $1; exit}')"
  if [[ -z "$device" ]]; then
    echo "==> No ADB device connected. Skipping install (APKs are on Desktop)."
    return 0
  fi
  local packages other="app.mooziac.android.debug"
  if [[ "$pkg_id" == "$other" ]]; then other="app.mooziac.android"; fi
  if ! packages="$(adb -s "$device" shell pm list packages app.mooziac.android | tr -d '\r')"; then
    echo "Could not check installed packages. Skipping automatic install." >&2
    return 1
  fi
  if grep -Fxq "package:$other" <<< "$packages" && ! grep -Fxq "package:$pkg_id" <<< "$packages"; then
    echo "==> Only $other is installed. Skipping $pkg_id to avoid a second app. APKs are on Desktop."
    return 0
  fi
  echo "==> Installing $(basename "$apk_path") onto $device..."
  if ! adb -s "$device" install -r "$apk_path"; then
    echo "Install failed. Keeping the existing app and its data. Check the ADB error above." >&2
    return 1
  fi
  echo "==> Launching $pkg_id..."
  adb -s "$device" shell monkey -p "$pkg_id" -c android.intent.category.LAUNCHER 1
}

case "$MODE" in
  release|beta)
    if [[ -f "$VERSION_FILE" ]]; then
      LAST_CODE="$(cat "$VERSION_FILE")"
    else
      LAST_CODE=0
    fi
    VERSION_CODE=$((LAST_CODE + 1))
    if [[ -n "${2:-}" ]]; then
      VERSION_NAME="$2"
    else
      VERSION_NAME="beta-0.0.${VERSION_CODE}"
    fi
    RELEASE_NOTES="${3:-Bug fixes and improvements}"

    echo "==> Building Release APKs ($VERSION_NAME, code $VERSION_CODE)..."
    ./gradlew :app:assembleRelease --no-daemon \
      -Pmooziac.versionCode="$VERSION_CODE" \
      -Pmooziac.versionName="$VERSION_NAME"

    ARM64_APK="app/build/outputs/apk/release/app-arm64-v8a-release.apk"
    ARM32_APK="app/build/outputs/apk/release/app-armeabi-v7a-release.apk"
    UNIV_APK="app/build/outputs/apk/release/app-universal-release.apk"
    verify_release_apks "$ARM64_APK" "$ARM32_APK" "$UNIV_APK"
    echo "$VERSION_CODE" > "$VERSION_FILE"
    cp "$ARM64_APK" "${DESKTOP_DIR}/Mooziac-arm64-v8a.apk"
    cp "$ARM32_APK" "${DESKTOP_DIR}/Mooziac-armeabi-v7a-32bit.apk"
    cp "$UNIV_APK" "${DESKTOP_DIR}/Mooziac-universal.apk"
    ls -lh "${DESKTOP_DIR}/Mooziac-arm64-v8a.apk" "${DESKTOP_DIR}/Mooziac-armeabi-v7a-32bit.apk" "${DESKTOP_DIR}/Mooziac-universal.apk"

    VERSION_JSON="${ROOT_DIR}/app/build/outputs/apk/release/version.json"
    release_dir="$VPS_DIR/releases/$VERSION_CODE"
    release_url="$VPS_BASE_URL/releases/$VERSION_CODE"
    cat > "$VERSION_JSON" <<EOF
{
  "versionCode": ${VERSION_CODE},
  "versionName": "${VERSION_NAME}",
  "notes": "${RELEASE_NOTES}",
  "apkUrl": "${release_url}/Mooziac-universal.apk",
  "apks": {
    "arm64-v8a": "${release_url}/Mooziac-arm64-v8a.apk",
    "armeabi-v7a": "${release_url}/Mooziac-armeabi-v7a-32bit.apk",
    "universal": "${release_url}/Mooziac-universal.apk"
  }
}
EOF
    echo "==> Uploading $VERSION_NAME to $VPS_HOST:$VPS_DIR..."
    ssh -i "$VPS_KEY" -o BatchMode=yes "$VPS_HOST" \
      "mkdir -p '$VPS_DIR/releases' && mkdir '$release_dir'"
    scp -i "$VPS_KEY" -o BatchMode=yes \
      "${DESKTOP_DIR}/Mooziac-arm64-v8a.apk" \
      "${DESKTOP_DIR}/Mooziac-armeabi-v7a-32bit.apk" \
      "${DESKTOP_DIR}/Mooziac-universal.apk" \
      "${VPS_HOST}:${release_dir}/"
    scp -i "$VPS_KEY" -o BatchMode=yes "$VERSION_JSON" "${VPS_HOST}:${release_dir}/version.json"
    ssh -i "$VPS_KEY" -o BatchMode=yes "$VPS_HOST" \
      "mv '$release_dir/version.json' '$VPS_DIR/version.json'"
    echo "==> Published $VERSION_NAME at ${VPS_BASE_URL}/version.json"

    zip_source
    install_and_launch "${DESKTOP_DIR}/Mooziac-universal.apk" "app.mooziac.android"
    ;;
  debug)
    echo "==> Building Debug APK..."
    ./gradlew :app:assembleDebug --no-daemon
    DEBUG_APK="app/build/outputs/apk/debug/app-universal-debug.apk"
    cp "$DEBUG_APK" "${DESKTOP_DIR}/Mooziac-debug.apk"
    ls -lh "${DESKTOP_DIR}/Mooziac-debug.apk"
    zip_source
    install_and_launch "${DESKTOP_DIR}/Mooziac-debug.apk" "app.mooziac.android.debug"
    ;;
  raw)
    echo "==> Building Raw (unminified) Universal & Split APKs..."
    ./gradlew :app:assembleRaw --no-daemon
    cp "app/build/outputs/apk/raw/app-universal-raw.apk" "${DESKTOP_DIR}/Mooziac-universal-raw.apk"
    cp "app/build/outputs/apk/raw/app-arm64-v8a-raw.apk" "${DESKTOP_DIR}/Mooziac-arm64-v8a-raw.apk"
    cp "app/build/outputs/apk/raw/app-armeabi-v7a-raw.apk" "${DESKTOP_DIR}/Mooziac-armeabi-v7a-raw.apk"
    ls -lh "${DESKTOP_DIR}/Mooziac-universal-raw.apk" "${DESKTOP_DIR}/Mooziac-arm64-v8a-raw.apk" "${DESKTOP_DIR}/Mooziac-armeabi-v7a-raw.apk"
    install_and_launch "${DESKTOP_DIR}/Mooziac-universal-raw.apk" "app.mooziac.android"
    ;;
  zip)
    zip_source
    ;;
  *)
    echo "Usage: ./build-app.sh [release|beta|raw|debug|zip]"
    exit 1
    ;;
esac

echo "==> Done!"
