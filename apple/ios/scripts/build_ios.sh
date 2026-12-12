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
    summary="$(tail -n 15 "${LOG_FILE}" | tr '\n' ' ' | sed 's/  */ /g' | tail -c 900 || true)"
    echo "::error::rc=${rc}: ${summary}"
  fi
}
trap emit_failure_summary EXIT

run_logged() {
  "$@" 2>&1 | tee -a "${LOG_FILE}"
}

echo "==> Xcode version & iOS Simulator SDK:" | tee -a "${LOG_FILE}"
run_logged xcodebuild -version
IOS_SIM_SDK="$(xcrun --sdk iphonesimulator --show-sdk-version)"
echo "iphonesimulator SDK version: ${IOS_SIM_SDK}" | tee -a "${LOG_FILE}"

echo "==> Generating VaramozhiKeyboard.xcodeproj..." | tee -a "${LOG_FILE}"
(cd "${ROOT}" && run_logged xcodegen generate)

echo "==> Discovering eligible iOS Simulator matching SDK <= ${IOS_SIM_SDK}..." | tee -a "${LOG_FILE}"
SIM_DEST="$(IOS_SIM_SDK="${IOS_SIM_SDK}" python3 - <<'PYEOF'
import json, os, subprocess, sys

def ver_tuple(v):
    return tuple(int(x) for x in v.split(".") if x.isdigit())

sdk_ver = ver_tuple(os.environ.get("IOS_SIM_SDK", "99.0"))
runtimes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "runtimes", "-j"]))["runtimes"]
devices_by_rt = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]

ios_rts = [r for r in runtimes if r.get("isAvailable") and "iOS" in r.get("identifier", "")]
eligible = [r for r in ios_rts if ver_tuple(r.get("version", "0")) <= sdk_ver]
candidates = eligible if eligible else ios_rts
candidates.sort(key=lambda r: ver_tuple(r.get("version", "0")), reverse=True)

for rt in candidates:
    devs = devices_by_rt.get(rt["identifier"], [])
    for d in devs:
        if d.get("isAvailable") and "iPhone" in d.get("name", ""):
            print("platform=iOS Simulator,id=" + d["udid"])
            sys.exit(0)
    for d in devs:
        if d.get("isAvailable"):
            print("platform=iOS Simulator,id=" + d["udid"])
            sys.exit(0)

# Fallback: create a fresh iPhone simulator on the best matching iOS runtime.
if candidates:
    rt_id = candidates[0]["identifier"]
    dtypes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devicetypes", "-j"]))["devicetypes"]
    for dt in dtypes:
        if "iPhone" in dt.get("name", ""):
            udid = subprocess.check_output(["xcrun", "simctl", "create", "VaramozhiTestPhone", dt["identifier"], rt_id]).decode().strip()
            print("platform=iOS Simulator,id=" + udid)
            sys.exit(0)

print("NO_SIMULATOR_FOUND", file=sys.stderr)
sys.exit(1)
PYEOF
)"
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

echo "==> Verifying Keyboard Extension Info.plist (NSExtension + RequestsOpenAccess=false)..." | tee -a "${LOG_FILE}"
APPEX_PLIST="${APP_PATH}/PlugIns/Varamozhi Keyboard.appex/Info.plist"
APPEX_PLIST="${APPEX_PLIST}" python3 - <<'PYEOF'
import os, plistlib, sys
with open(os.environ["APPEX_PLIST"], "rb") as f:
    pl = plistlib.load(f)
ext = pl.get("NSExtension", {})
attrs = ext.get("NSExtensionAttributes", {})
assert ext.get("NSExtensionPointIdentifier") == "com.apple.keyboard-service", f"Bad ext: {ext}"
assert attrs.get("RequestsOpenAccess") is False, f"OpenAccess must be False: {attrs}"
assert pl.get("CFBundleDisplayName") == "Varamozhi Keyboard", f"Bad display name: {pl}"
print("Verified appex Info.plist: Varamozhi Keyboard, com.apple.keyboard-service, RequestsOpenAccess=False")
PYEOF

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
