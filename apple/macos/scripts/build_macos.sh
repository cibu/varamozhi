#!/usr/bin/env bash
# Builds universal (arm64 + x86_64) macOS Varamozhi Keyboard.app, .pkg installer, and .zip.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_DIR="${ROOT}/build"
DIST_DIR="${ROOT}/dist"
APP_NAME="Varamozhi Keyboard.app"
APP_DIR="${BUILD_DIR}/${APP_NAME}"
VERSION="1.0.0"

rm -rf "${BUILD_DIR}" "${DIST_DIR}"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources/en.lproj" "${DIST_DIR}"

echo "==> Running portable C++17 logic & Mozhi parity test suite..."
clang++ -std=c++17 -O2 -Wall -Wextra -Werror \
  -I"${ROOT}/core" \
  "${ROOT}/core/utf_util.cpp" \
  "${ROOT}/core/rule_compiler.cpp" \
  "${ROOT}/core/embedded_rules.cpp" \
  "${ROOT}/core/mozhi_engine.cpp" \
  "${ROOT}/tests/macos_logic_test.cpp" \
  -o "${BUILD_DIR}/macos_logic_test"
"${BUILD_DIR}/macos_logic_test"

echo "==> Compiling universal (arm64 + x86_64) VaramozhiKeyboard binary..."
clang++ -std=c++17 -O2 -Wall -Wextra -Werror \
  -arch arm64 -arch x86_64 \
  -mmacosx-version-min=12.0 \
  -fobjc-arc \
  -I"${ROOT}/core" -I"${ROOT}/src" \
  "${ROOT}/core/utf_util.cpp" \
  "${ROOT}/core/rule_compiler.cpp" \
  "${ROOT}/core/embedded_rules.cpp" \
  "${ROOT}/core/mozhi_engine.cpp" \
  "${ROOT}/src/VaramozhiController.mm" \
  "${ROOT}/src/main.mm" \
  -framework Cocoa \
  -framework Carbon \
  -framework InputMethodKit \
  -o "${APP_DIR}/Contents/MacOS/VaramozhiKeyboard"

echo "==> Assembling app bundle resources & AppIcon.icns..."
cp "${ROOT}/resources/Info.plist" "${APP_DIR}/Contents/Info.plist"
cp "${ROOT}/resources/en.lproj/InfoPlist.strings" "${APP_DIR}/Contents/Resources/en.lproj/InfoPlist.strings"
cp "${ROOT}/resources/menu_ml.png" "${APP_DIR}/Contents/Resources/"
cp "${ROOT}/resources/menu_ml@2x.png" "${APP_DIR}/Contents/Resources/"
cp "${ROOT}/resources/menu_en.png" "${APP_DIR}/Contents/Resources/"
cp "${ROOT}/resources/menu_en@2x.png" "${APP_DIR}/Contents/Resources/"

ICONSET="${BUILD_DIR}/AppIcon.iconset"
mkdir -p "${ICONSET}"
SRC_PNG="${ROOT}/resources/app_icon_512.png"
for sz in 16 32 128 256 512; do
  sips -z ${sz} ${sz} "${SRC_PNG}" --out "${ICONSET}/icon_${sz}x${sz}.png" >/dev/null
  sz2=$((sz * 2))
  if [[ ${sz2} -le 512 ]]; then
    sips -z ${sz2} ${sz2} "${SRC_PNG}" --out "${ICONSET}/icon_${sz}x${sz}@2x.png" >/dev/null
  fi
done
iconutil -c icns "${ICONSET}" -o "${APP_DIR}/Contents/Resources/AppIcon.icns"

if [[ -n "${WEBAPP_HTML:-}" && -f "${WEBAPP_HTML}" ]]; then
  mkdir -p "${APP_DIR}/Contents/Resources/help"
  cp "${WEBAPP_HTML}" "${APP_DIR}/Contents/Resources/help/varamozhi.html"
fi

codesign --force --deep --sign - "${APP_DIR}"
lipo -info "${APP_DIR}/Contents/MacOS/VaramozhiKeyboard"

echo "==> Building VaramozhiKeyboard-macOS.pkg..."
PKG_ROOT="${BUILD_DIR}/pkg-root"
PKG_SCRIPTS="${BUILD_DIR}/pkg-scripts"
mkdir -p "${PKG_ROOT}/Library/Input Methods" "${PKG_SCRIPTS}"
ditto "${APP_DIR}" "${PKG_ROOT}/Library/Input Methods/${APP_NAME}"

cat > "${PKG_SCRIPTS}/postinstall" <<'POST'
#!/bin/sh
killall -9 VaramozhiKeyboard 2>/dev/null || true
exit 0
POST
chmod +x "${PKG_SCRIPTS}/postinstall"

pkgbuild \
  --root "${PKG_ROOT}" \
  --scripts "${PKG_SCRIPTS}" \
  --identifier "in.cibu.varamozhi.inputmethod.VaramozhiKeyboard" \
  --version "${VERSION}" \
  "${DIST_DIR}/VaramozhiKeyboard-macOS.pkg"

echo "==> Packaging VaramozhiKeyboard-macOS.zip..."
ZIP_STAGE="${BUILD_DIR}/zip-stage"
mkdir -p "${ZIP_STAGE}"
ditto "${APP_DIR}" "${ZIP_STAGE}/${APP_NAME}"
cat > "${ZIP_STAGE}/Install Varamozhi Keyboard.command" <<'CMD'
#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/Library/Input Methods/Varamozhi Keyboard.app"
mkdir -p "$HOME/Library/Input Methods"
rm -rf "$DEST"
cp -R "$DIR/Varamozhi Keyboard.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
killall -9 VaramozhiKeyboard 2>/dev/null || true
echo ""
echo "Installed Varamozhi Keyboard to: $DEST"
echo "Next: Open System Settings -> Keyboard -> Text Input -> Input Sources -> Edit -> +"
echo "      Search 'Malayalam' -> select 'Varamozhi Keyboard' -> Add."
echo "      (Log out and back in once if it does not appear immediately.)"
read -n 1 -s -r -p "Press any key to close..."
CMD
chmod +x "${ZIP_STAGE}/Install Varamozhi Keyboard.command"
(cd "${ZIP_STAGE}" && zip -rq "${DIST_DIR}/VaramozhiKeyboard-macOS.zip" .)

ls -lh "${DIST_DIR}"
shasum -a 256 "${DIST_DIR}/VaramozhiKeyboard-macOS.pkg" "${DIST_DIR}/VaramozhiKeyboard-macOS.zip"
