#!/usr/bin/env bash
# Generates Xcode project via XcodeGen, runs XCTest parity/picker/Unicode suite on iOS Simulator,
# builds an unsigned VaramozhiKeyboard-iOS.ipa (for AltStore/SideStore/Xcode), and packages the
# ready-to-open Xcode project archive VaramozhiKeyboard-iOS-Xcode.zip.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_DIR="${ROOT}/build"
DIST_DIR="${ROOT}/dist"
LOG_FILE="${BUILD_DIR}/ios_build.log"

rm -rf "${BUILD_DIR}" "${DIST_DIR}" "${ROOT}/VaramozhiKeyboard.xcodeproj"
mkdir -p "${BUILD_DIR}" "${DIST_DIR}"

emit_failure_summary() {
  if [[ -f "${LOG_FILE}" ]]; then
    echo "=== Last 40 log lines ==="
    tail -n 40 "${LOG_FILE}" || true
    ERR_LINE="$(grep -E "(error:|FAIL|xcodebuild:|Unable to find)" "${LOG_FILE}" | tail -n 12 | tr '\n' ' ' | cut -c1-900 || true)"
    if [[ -n "${ERR_LINE}" ]]; then
      echo "::error::${ERR_LINE}"
    fi
  fi
}
trap emit_failure_summary ERR

echo "==> Generating VaramozhiKeyboard.xcodeproj..."
(cd "${ROOT}" && xcodegen generate)

echo "==> Discovering valid iOS Simulator destination via xcodebuild -showdestinations..."
DEST_OUT="$(xcodebuild -showdestinations \
  -project "${ROOT}/VaramozhiKeyboard.xcodeproj" \
  -scheme VaramozhiKeyboard 2>&1 || true)"
echo "${DEST_OUT}"

SIM_ID="$(printf '%s\n' "${DEST_OUT}" | python3 -c '
import re, sys
text = sys.stdin.read()
for line in text.splitlines():
    if "platform:iOS Simulator" in line and "placeholder" not in line and "iPhone" in line:
        m = re.search(r"\bid:([^,\}]+)", line)
        if m:
            print(m.group(1).strip())
            sys.exit(0)
for line in text.splitlines():
    if "platform:iOS Simulator" in line and "placeholder" not in line:
        m = re.search(r"\bid:([^,\}]+)", line)
        if m:
            print(m.group(1).strip())
            sys.exit(0)
sys.exit(1)
')"
echo "Selected Simulator UDID: ${SIM_ID}"

echo "==> Running XCTest suite (3,684 v2 parity + repositioned cursor + 26x32 picker + 118/118 Unicode)..."
xcodebuild test \
  -project "${ROOT}/VaramozhiKeyboard.xcodeproj" \
  -scheme VaramozhiKeyboard \
  -destination "platform=iOS Simulator,id=${SIM_ID}" \
  -derivedDataPath "${BUILD_DIR}/DerivedSim" 2>&1 | tee "${LOG_FILE}"

echo "==> Building Release iPhoneOS app + Keyboard Extension (unsigned)..."
xcodebuild build \
  -project "${ROOT}/VaramozhiKeyboard.xcodeproj" \
  -scheme VaramozhiKeyboard \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "${BUILD_DIR}/DerivedDevice" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" 2>&1 | tee -a "${LOG_FILE}"

APP_PATH="${BUILD_DIR}/DerivedDevice/Build/Products/Release-iphoneos/Varamozhi Keyboard.app"
if [[ ! -d "${APP_PATH}" ]]; then
  echo "ERROR: Built app not found at ${APP_PATH}" >&2
  exit 1
fi

echo "==> Packaging dist/VaramozhiKeyboard-iOS.ipa..."
IPA_STAGE="${BUILD_DIR}/ipa-stage"
mkdir -p "${IPA_STAGE}/Payload"
ditto "${APP_PATH}" "${IPA_STAGE}/Payload/Varamozhi Keyboard.app"
(cd "${IPA_STAGE}" && zip -rq "${DIST_DIR}/VaramozhiKeyboard-iOS.ipa" Payload)

echo "==> Packaging dist/VaramozhiKeyboard-iOS-Xcode.zip..."
XCODE_STAGE="${BUILD_DIR}/xcode-stage/VaramozhiKeyboard-iOS"
mkdir -p "${XCODE_STAGE}"
for item in App KeyboardExtension Shared Tests VaramozhiKeyboard.xcodeproj project.yml README.md; do
  if [[ -e "${ROOT}/${item}" ]]; then
    cp -R "${ROOT}/${item}" "${XCODE_STAGE}/"
  fi
done
(cd "${BUILD_DIR}/xcode-stage" && zip -rq "${DIST_DIR}/VaramozhiKeyboard-iOS-Xcode.zip" VaramozhiKeyboard-iOS)

ls -lh "${DIST_DIR}"
shasum -a 256 "${DIST_DIR}/VaramozhiKeyboard-iOS.ipa" "${DIST_DIR}/VaramozhiKeyboard-iOS-Xcode.zip"
