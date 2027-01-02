#!/usr/bin/env bash
# Runs the Swift + C++17 parity/cursor/picker/Unicode logic suite natively on macOS, generates
# VaramozhiKeyboard.xcodeproj via XcodeGen, compiles the Simulator test bundle + Release iPhoneOS
# app & Keyboard Extension, verifies the appex Info.plist, and packages .ipa + Xcode .zip.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_DIR="${ROOT}/build"
DIST_DIR="${ROOT}/dist"
LOG_FILE="${BUILD_DIR}/ios_build.log"

rm -rf "${BUILD_DIR}" "${DIST_DIR}" "${ROOT}/VaramozhiKeyboard.xcodeproj"
mkdir -p "${BUILD_DIR}/test_obj" "${DIST_DIR}"
: > "${LOG_FILE}"

emit_failure_summary() {
  local rc=$?
  if [[ ${rc} -ne 0 ]]; then
    echo "=== FAILED (rc=${rc}): last 40 lines ==="
    tail -n 40 "${LOG_FILE}" || true
    # Compiler errors and test mismatches as annotations, ten lines to an annotation, so a
    # failed run can be diagnosed from the run page without downloading the log.
    local errors
    errors="$(grep -E "error:|^FAIL|MISMATCH|^  expected:|^  actual:" "${LOG_FILE}" \
      | sed -E "s#^/[^ :]*/(App|KeyboardExtension|Shared|Tests|scripts)/#\1/#" \
      | awk '!seen[$0]++' | head -n 60 | cut -c1-300 || true)"
    if [[ -n "${errors}" ]]; then
      local chunk="" count=0 line
      while IFS= read -r line; do
        line="${line//%/%25}"
        chunk+="${line}%0A"
        count=$((count + 1))
        if (( count % 10 == 0 )); then
          echo "::error::${chunk}"
          chunk=""
        fi
      done <<< "${errors}"
      if [[ -n "${chunk}" ]]; then
        echo "::error::${chunk}"
      fi
    fi
    local summary
    summary="$(tail -n 15 "${LOG_FILE}" | tr '\n' ' ' | sed 's/  */ /g' | tail -c 900 || true)"
    echo "::error::rc=${rc}: ${summary}"
  fi
}
trap emit_failure_summary EXIT

run_logged() {
  "$@" 2>&1 | tee -a "${LOG_FILE}"
}

echo "==> 1/5 Compiling and running Swift (all 50 Shared/*.swift modules) + C++17 shared logic suite..." | tee -a "${LOG_FILE}"
for src in utf_util.cpp rule_compiler.cpp embedded_rules.cpp mozhi_engine.cpp; do
  run_logged clang++ -std=c++17 -O2 -Wall -Wextra -Werror \
    -I"${ROOT}/Shared/Core" \
    -c "${ROOT}/Shared/Core/${src}" \
    -o "${BUILD_DIR}/test_obj/${src}.o"
done
run_logged clang++ -std=c++17 -O2 -Wall -Wextra -Werror -fobjc-arc \
  -I"${ROOT}/Shared" -I"${ROOT}/Shared/Core" \
  -c "${ROOT}/Shared/VaramozhiCoreBridge.mm" \
  -o "${BUILD_DIR}/test_obj/VaramozhiCoreBridge.mm.o"

run_logged swiftc -O -swift-version 5 \
  -import-objc-header "${ROOT}/Shared/Varamozhi-Bridging-Header.h" \
  -Xcc -I"${ROOT}/Shared" \
  "${ROOT}/Shared/"*.swift \
  "${ROOT}/scripts/run_swift_logic_tests.swift" \
  "${BUILD_DIR}/test_obj/"*.o \
  -lc++ -framework Foundation \
  -o "${BUILD_DIR}/varamozhi_ios_logic_test"

run_logged "${BUILD_DIR}/varamozhi_ios_logic_test" \
  "${ROOT}/Tests/Resources/Tests.tsv" \
  "${ROOT}/Shared/Resources" \
  "${ROOT}/Tests/Resources"
# Surface all golden parity summary lines on the GitHub Actions run page.
grep -E "^\[PASS\] " "${LOG_FILE}" | sed 's/^/::notice::/' || true

echo "==> 2/5 Generating VaramozhiKeyboard.xcodeproj..." | tee -a "${LOG_FILE}"
(cd "${ROOT}" && run_logged xcodegen generate)

echo "==> 3/5 Verifying iOS Simulator build-for-testing (App + Keyboard Extension + XCTest target)..." | tee -a "${LOG_FILE}"
run_logged xcodebuild build-for-testing \
  -project "${ROOT}/VaramozhiKeyboard.xcodeproj" \
  -scheme VaramozhiKeyboard \
  -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "${BUILD_DIR}/DerivedSim" \
  CODE_SIGNING_ALLOWED=NO

echo "==> 4/5 Building Release iPhoneOS app + Keyboard Extension (unsigned)..." | tee -a "${LOG_FILE}"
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

echo "==> 5/5 Verifying App & Keyboard Extension Info.plist and packaging .ipa + Xcode .zip..." | tee -a "${LOG_FILE}"
APP_PLIST="${APP_PATH}/Info.plist"
APPEX_PLIST="${APP_PATH}/PlugIns/Varamozhi Keyboard.appex/Info.plist"
APP_PLIST="${APP_PLIST}" APPEX_PLIST="${APPEX_PLIST}" python3 - <<'PYEOF' | tee -a "${LOG_FILE}"
import os, plistlib
with open(os.environ["APP_PLIST"], "rb") as f:
    app_pl = plistlib.load(f)
assert app_pl.get("CFBundleShortVersionString") == "2.0.2", f"Bad app version: {app_pl}"
assert app_pl.get("CFBundleVersion") == "18", f"Bad app build: {app_pl}"

with open(os.environ["APPEX_PLIST"], "rb") as f:
    pl = plistlib.load(f)
ext = pl.get("NSExtension", {})
attrs = ext.get("NSExtensionAttributes", {})
assert ext.get("NSExtensionPointIdentifier") == "com.apple.keyboard-service", f"Bad ext: {ext}"
assert attrs.get("RequestsOpenAccess") is False, f"OpenAccess must be False: {attrs}"
assert pl.get("CFBundleDisplayName") == "Malayalam (Mozhi)", f"Bad display name: {pl}"
assert pl.get("CFBundleShortVersionString") == "2.0.2", f"Bad appex version: {pl}"
assert pl.get("CFBundleVersion") == "18", f"Bad appex build: {pl}"
print("Verified app & appex Info.plist: v2.0.2 (build 18), Malayalam (Mozhi), com.apple.keyboard-service, RequestsOpenAccess=False")
PYEOF

IPA_STAGE="${BUILD_DIR}/ipa-stage"
mkdir -p "${IPA_STAGE}/Payload"
ditto "${APP_PATH}" "${IPA_STAGE}/Payload/Varamozhi Keyboard.app"
(cd "${IPA_STAGE}" && zip -rq "${DIST_DIR}/VaramozhiKeyboard-iOS.ipa" Payload)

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
