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
: > "${LOG_FILE}"

emit_failure_summary() {
  local rc=$?
  if [[ ${rc} -ne 0 ]]; then
    echo "=== FAILED (rc=${rc}) — last 40 lines ==="
    tail -n 40 "${LOG_FILE}" || true
    local summary
    summary="$(tail -n 25 "${LOG_FILE}" | tr '\n' ' ' | sed 's/  */ /g' | cut -c1-900 || true)"
    echo "::error::rc=${rc}: ${summary}"
  fi
}
trap emit_failure_summary EXIT

run_logged() {
  "$@" 2>&1 | tee -a "${LOG_FILE}"
}

echo "==> Xcode version & SDKs:" | tee -a "${LOG_FILE}"
run_logged xcodebuild -version
run_logged xcodebuild -showsdks

echo "==> Generating VaramozhiKeyboard.xcodeproj..." | tee -a "${LOG_FILE}"
(cd "${ROOT}" && run_logged xcodegen generate)

echo "==> Listing available iOS Simulators..." | tee -a "${LOG_FILE}"
SIM_JSON="$(xcrun simctl list devices available -j)"
SIM_DEST="$(python3 -c '
import json, subprocess, sys
runtimes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "runtimes", "-j"]))["runtimes"]
ios_rts = [r for r in runtimes if r.get("isAvailable") and "iOS" in r.get("identifier", "")]
ios_rts.sort(key=lambda r: tuple(int(x) for x in r.get("version", "0").split(".") if x.isdigit()), reverse=True)
devices_by_rt = json.loads(sys.stdin.read())["devices"]
for rt in ios_rts:
    for d in devices_by_rt.get(rt["identifier"], []):
        if d.get("isAvailable") and "iPhone" in d.get("name", ""):
            print("platform=iOS Simulator,id=" + d["udid"])
            sys.exit(0)
for rt in ios_rts:
    for d in devices_by_rt.get(rt["identifier"], []):
        if d.get("isAvailable"):
            print("platform=iOS Simulator,id=" + d["udid"])
            sys.exit(0)
print("generic/platform=iOS Simulator")
' <<< "${SIM_JSON}")"
echo "Selected Simulator destination: ${SIM_DEST}" | tee -a "${LOG_FILE}"

echo "==> Running XCTest suite (3,684 v2 parity + repositioned cursor + 26x32 picker + 118/118 Unicode)..." | tee -a "${LOG_FILE}"
run_logged xcodebuild test \
  -project "${ROOT}/VaramozhiKeyboard.xcodeproj" \
  -scheme VaramozhiKeyboard \
  -destination "${SIM_DEST}" \
  -derivedDataPath "${BUILD_DIR}/DerivedSim"

echo "==> Building Release iPhoneOS app + Keyboard Extension (unsigned)..." | tee -a "${LOG_FILE}"
run_logged xcodebuild build \
  -project "${ROOT}/VaramozhiKeyboard.xcodeproj" \
  -scheme VaramozhiKeyboard \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "${BUILD_DIR}/DerivedDevice" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY=""

APP_PATH="${BUILD_DIR}/DerivedDevice/Build/Products/Release-iphoneos/Varamozhi Keyboard.app"
if [[ ! -d "${APP_PATH}" ]]; then
  echo "ERROR: Built app not found at ${APP_PATH}" | tee -a "${LOG_FILE}"
  exit 1
fi

echo "==> Packaging dist/VaramozhiKeyboard-iOS.ipa..." | tee -a "${LOG_FILE}"
IPA_STAGE="${BUILD_DIR}/ipa-stage"
mkdir -p "${IPA_STAGE}/Payload"
ditto "${APP_PATH}" "${IPA_STAGE}/Payload/Varamozhi Keyboard.app"
(cd "${IPA_STAGE}" && zip -rq "${DIST_DIR}/VaramozhiKeyboard-iOS.ipa" Payload)

echo "==> Packaging dist/VaramozhiKeyboard-iOS-Xcode.zip..." | tee -a "${LOG_FILE}"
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
