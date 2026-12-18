#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DESKTOP_DIR="${HOME}/Desktop"
MODE="${1:-release}"
GRADLE_KTS="${ROOT_DIR}/app/build.gradle.kts"
GITHUB_REPO="shirkeharsh/mooziac"

cd "$ROOT_DIR"
chmod +x ./gradlew

current_version_code() {
  sed -n 's/.*versionCode = .*?: \([0-9][0-9]*\).*/\1/p' "$GRADLE_KTS" | head -n1
}

current_version_name() {
  sed -n 's/.*versionName = .*?: "\([^"]*\)".*/\1/p' "$GRADLE_KTS" | head -n1
}

bump_patch_version() {
  local ver="$1"
  local major minor patch
  IFS='.' read -r major minor patch <<< "$ver"
  echo "${major}.${minor}.$(( ${patch:-0} + 1 ))"
}

update_gradle_version() {
  local code="$1"
  local name="$2"
  python3 - "$GRADLE_KTS" "$code" "$name" <<'PY'
import re, sys
path, code, name = sys.argv[1:4]
text = open(path, 'r', encoding='utf-8').read()
text = re.sub(r'(versionCode = \(project\.findProperty\("mooziac\.versionCode"\) as String\?\)\?\.toIntOrNull\(\) \?: )\d+', rf'\g<1>{code}', text)
text = re.sub(r'(versionName = \(project\.findProperty\("mooziac\.versionName"\) as String\?\)\? \?: ")[^"]+(")', rf'\g<1>{name}\g<2>', text)
open(path, 'w', encoding='utf-8').write(text)
PY
}

build_and_verify_release() {
  local code="$1"
  local name="$2"
  VERSION_CODE="$code"
  VERSION_NAME="$name"

  echo "==> Building Release APKs ($VERSION_NAME, versionCode $VERSION_CODE)..."
  ./gradlew :app:assembleRelease --no-daemon \
    -Pmooziac.versionCode="$VERSION_CODE" \
    -Pmooziac.versionName="$VERSION_NAME"

  ARM64_APK="app/build/outputs/apk/release/app-arm64-v8a-release.apk"
  ARM32_APK="app/build/outputs/apk/release/app-armeabi-v7a-release.apk"
  UNIV_APK="app/build/outputs/apk/release/app-universal-release.apk"
  verify_release_apks "$ARM64_APK" "$ARM32_APK" "$UNIV_APK"

  cp "$ARM64_APK" "${DESKTOP_DIR}/Mooziac-arm64-v8a.apk"
  cp "$ARM32_APK" "${DESKTOP_DIR}/Mooziac-armeabi-v7a-32bit.apk"
  cp "$UNIV_APK" "${DESKTOP_DIR}/Mooziac-universal.apk"
  ls -lh "${DESKTOP_DIR}/Mooziac-arm64-v8a.apk" "${DESKTOP_DIR}/Mooziac-armeabi-v7a-32bit.apk" "${DESKTOP_DIR}/Mooziac-universal.apk"
}

publish_to_github() {
  local code="$1"
  local name="$2"
  local notes="$3"
  local tag="${4:-}"

  if ! command -v gh >/dev/null 2>&1; then
    echo "GitHub CLI (gh) is required for 'publish'. Install with: brew install gh" >&2
    return 1
  fi

  if [[ -z "$tag" ]]; then
    tag="$(gh release view -R "$GITHUB_REPO" --json tagName --jq '.tagName')"
  fi

  echo "==> Uploading APKs to GitHub Release $tag ($GITHUB_REPO)..."
  if gh release view "$tag" -R "$GITHUB_REPO" >/dev/null 2>&1; then
    gh release upload "$tag" \
      "${DESKTOP_DIR}/Mooziac-arm64-v8a.apk" \
      "${DESKTOP_DIR}/Mooziac-armeabi-v7a-32bit.apk" \
      "${DESKTOP_DIR}/Mooziac-universal.apk" \
      --clobber -R "$GITHUB_REPO"

    local body_file
    body_file="$(mktemp)"
    gh release view "$tag" -R "$GITHUB_REPO" --json body --jq '.body' > "$body_file"
    python3 - "$body_file" "$name" "$code" "$notes" <<'PY'
import re, sys
path, name, code, notes = sys.argv[1:5]
body = open(path, 'r', encoding='utf-8').read()
body = re.sub(r'<!--\s*versionCode\s*:\s*\d+\s*-->\s*', '', body).rstrip()
new_section = f"### Android (v{name})\n- {notes}"
if re.search(r'###\s*Android\s*\([^)]+\)', body):
    body = re.sub(r'###\s*Android\s*\([^)]+\)[\s\S]*?(?=\n###\s|\Z)', new_section, body)
else:
    body = (body + "\n\n" + new_section).strip()
body = body.rstrip() + f"\n\n<!-- versionCode: {code} -->\n"
open(path, 'w', encoding='utf-8').write(body)
PY
    gh release edit "$tag" -R "$GITHUB_REPO" --notes-file "$body_file"
    rm -f "$body_file"
  else
    local notes_body
    notes_body="$(printf '### Android (v%s)\n- %s\n\n<!-- versionCode: %s -->\n' "$name" "$notes" "$code")"
    gh release create "$tag" \
      "${DESKTOP_DIR}/Mooziac-arm64-v8a.apk" \
      "${DESKTOP_DIR}/Mooziac-armeabi-v7a-32bit.apk" \
      "${DESKTOP_DIR}/Mooziac-universal.apk" \
      --title "Mooziac Android v${name}" \
      --notes "$notes_body" \
      -R "$GITHUB_REPO"
  fi
  echo "==> Published Android v${name} (versionCode ${code}) to GitHub Release ${tag}!"
}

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
  release|publish|beta)
    CUR_CODE="$(current_version_code)"
    CUR_NAME="$(current_version_name)"
    CUR_CODE="${CUR_CODE:-1}"
    CUR_NAME="${CUR_NAME:-1.0.0}"

    VERSION_CODE=$((CUR_CODE + 1))
    VERSION_NAME="${2:-$(bump_patch_version "$CUR_NAME")}"
    RELEASE_NOTES="${3:-Bug fixes and improvements}"
    TARGET_TAG="${4:-}"

    update_gradle_version "$VERSION_CODE" "$VERSION_NAME"
    build_and_verify_release "$VERSION_CODE" "$VERSION_NAME"

    if [[ "$MODE" == "publish" ]]; then
      publish_to_github "$VERSION_CODE" "$VERSION_NAME" "$RELEASE_NOTES" "$TARGET_TAG"
    fi

    zip_source
    install_and_launch "${DESKTOP_DIR}/Mooziac-universal.apk" "app.mooziac.android"
    ;;
  rebuild)
    VERSION_CODE="$(current_version_code)"
    VERSION_NAME="$(current_version_name)"
    VERSION_CODE="${VERSION_CODE:-1}"
    VERSION_NAME="${VERSION_NAME:-1.0.0}"
    build_and_verify_release "$VERSION_CODE" "$VERSION_NAME"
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
    echo "Usage: ./build-app.sh [release|publish|rebuild|raw|debug|zip] [versionName] [notes] [tag]"
    exit 1
    ;;
esac

echo "==> Done!"
