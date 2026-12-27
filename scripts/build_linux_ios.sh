#!/usr/bin/env bash
set -euo pipefail

# Cross-compiles TWO zero-dependency arm64 iOS dylibs directly on Linux (Ubuntu)
# using clang + ld64.lld + Theos iOS SDK + Procursus ldid:
#   1. IGFarm.dylib      (Keychain/AppGroup/UserDefaults/IDFV isolator + RU Reels Warmup AutoClicker)
#   2. IGIsolator.dylib  (Standalone headless isolator, zero UI)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${ROOT_DIR}"

OUT_DIR="${1:-build}"
SDK_PATH="${IOS_SDK_PATH:-/tmp/ios-toolchain/sdk/iPhoneOS16.5.sdk}"
LDID_BIN="${LDID_BIN:-/tmp/ios-toolchain/ldid_linux_x86_64}"
CLANG_BIN="${CLANG_BIN:-clang}"
MIN_IOS="14.0"
TARGET_TRIPLE="arm64-apple-ios${MIN_IOS}"

ZSF_ADD="ZSFakeTouch/ZSFakeTouchDome/ZSFakeTouch/addition"

if [ ! -d "${SDK_PATH}" ]; then
    echo "Error: iOS SDK not found at ${SDK_PATH}" >&2
    exit 1
fi
if [ ! -x "${LDID_BIN}" ]; then
    echo "Error: ldid not found or not executable at ${LDID_BIN}" >&2
    exit 1
fi

rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}/obj"

C_FLAGS=(
    -target "${TARGET_TRIPLE}"
    -isysroot "${SDK_PATH}"
    -O2
    -Wall
    -Wno-deprecated-declarations
    -I src
)

OBJC_FLAGS=(
    -target "${TARGET_TRIPLE}"
    -isysroot "${SDK_PATH}"
    -fobjc-arc
    -O2
    -Wall
    -Wno-deprecated-declarations
    -I src
    -I "${ZSF_ADD}"
)

echo "[1/4] Compiling core isolator modules for ${TARGET_TRIPLE}..."
"${CLANG_BIN}" "${C_FLAGS[@]}" -c src/IGRebind.c -o "${OUT_DIR}/obj/IGRebind.o"
"${CLANG_BIN}" "${OBJC_FLAGS[@]}" -c src/IGIsolator.m -o "${OUT_DIR}/obj/IGIsolator.o"
"${CLANG_BIN}" "${OBJC_FLAGS[@]}" -c IsolatorOnly.m -o "${OUT_DIR}/obj/IsolatorOnly.o"

echo "[2/4] Linking & signing standalone IGIsolator.dylib..."
"${CLANG_BIN}" \
    -target "${TARGET_TRIPLE}" \
    -isysroot "${SDK_PATH}" \
    -fuse-ld=lld \
    -dynamiclib \
    -ObjC \
    -Wl,-install_name,"@rpath/IGIsolator.dylib" \
    -framework Foundation \
    -framework Security \
    -framework UIKit \
    "${OUT_DIR}/obj/IGRebind.o" \
    "${OUT_DIR}/obj/IGIsolator.o" \
    "${OUT_DIR}/obj/IsolatorOnly.o" \
    -o "${OUT_DIR}/IGIsolator.dylib"

"${LDID_BIN}" -S "${OUT_DIR}/IGIsolator.dylib"

echo "[3/4] Compiling AutoClicker modules & IGFarm.dylib..."
CLICKER_SOURCES=(
    "src/ACCompat.m"
    "src/ACIOHIDEvent.m"
    "src/ACModels.m"
    "src/ACTouchEngine.m"
    "src/ACTouchRecorder.m"
    "src/ACOverlayViews.m"
    "src/ACSettingsPanelView.m"
    "src/IGVaultTOTP.m"
    "src/IGTextInjector.m"
    "src/IGVaultStore.m"
    "src/IGVaultPanelView.m"
    "src/ACAutoClickerController.m"
    "${ZSF_ADD}/UITouch-KIFAdditions.m"
)

FARM_OBJS=(
    "${OUT_DIR}/obj/IGRebind.o"
    "${OUT_DIR}/obj/IGIsolator.o"
)

"${CLANG_BIN}" "${OBJC_FLAGS[@]}" -x objective-c -c Tweak.x -o "${OUT_DIR}/obj/Tweak.o"
FARM_OBJS+=("${OUT_DIR}/obj/Tweak.o")

for src in "${CLICKER_SOURCES[@]}"; do
    base="$(basename "${src}" .m)"
    obj="${OUT_DIR}/obj/${base}.o"
    "${CLANG_BIN}" "${OBJC_FLAGS[@]}" -c "${src}" -o "${obj}"
    FARM_OBJS+=("${obj}")
done

"${CLANG_BIN}" \
    -target "${TARGET_TRIPLE}" \
    -isysroot "${SDK_PATH}" \
    -fuse-ld=lld \
    -dynamiclib \
    -ObjC \
    -Wl,-install_name,"@rpath/IGFarm.dylib" \
    -framework Foundation \
    -framework Security \
    -framework UIKit \
    -framework CoreGraphics \
    -framework QuartzCore \
    "${FARM_OBJS[@]}" \
    -o "${OUT_DIR}/IGFarm.dylib"

"${LDID_BIN}" -S "${OUT_DIR}/IGFarm.dylib"

echo "[4/4] Verification:"
file "${OUT_DIR}/IGFarm.dylib" "${OUT_DIR}/IGIsolator.dylib"
ls -lh "${OUT_DIR}/IGFarm.dylib" "${OUT_DIR}/IGIsolator.dylib"
echo "SUCCESS!"
