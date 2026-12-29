#!/bin/bash
# Build a universal (arm64 + x86_64 when the SDK supports both) ad-hoc signed
# Teleprompter.app and package it as a portable ZIP with Chinese usage notes.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Teleprompter"
DISPLAY_NAME="提词器"
MIN_OS="13.0"
SDK="$(xcrun --show-sdk-path)"
OBJ_DIR="build/obj"
STAGE_DIR="build/Teleprompter-macOS"
BUNDLE="${STAGE_DIR}/${DISPLAY_NAME}.app"
ZIP_PATH="build/Teleprompter-macOS.zip"

rm -rf build/obj build/Teleprompter-macOS build/Teleprompter-macOS.zip
mkdir -p "${OBJ_DIR}"

ARCHS=()
for arch in arm64 x86_64; do
    log="${OBJ_DIR}/${arch}.log"
    if swiftc -swift-version 5 -O \
        -target "${arch}-apple-macos${MIN_OS}" \
        -sdk "${SDK}" \
        src/main.swift -o "${OBJ_DIR}/${APP_NAME}-${arch}" >"${log}" 2>&1; then
        echo "compiled: ${arch}"
        ARCHS+=("${arch}")
    else
        echo "skipped:  ${arch} (toolchain/SDK cannot build it)"
        tail -n 4 "${log}" || true
    fi
done

if [ "${#ARCHS[@]}" -eq 0 ]; then
    echo "error: no architecture could be compiled" >&2
    exit 1
fi

if [ "${#ARCHS[@]}" -gt 1 ]; then
    lipo -create -output "${OBJ_DIR}/${APP_NAME}" \
        "${OBJ_DIR}/${APP_NAME}-arm64" "${OBJ_DIR}/${APP_NAME}-x86_64"
else
    cp "${OBJ_DIR}/${APP_NAME}-${ARCHS[0]}" "${OBJ_DIR}/${APP_NAME}"
fi

mkdir -p "${BUNDLE}/Contents/MacOS" "${BUNDLE}/Contents/Resources"
cp Info.plist "${BUNDLE}/Contents/Info.plist"
printf 'APPL????' > "${BUNDLE}/Contents/PkgInfo"
cp "${OBJ_DIR}/${APP_NAME}" "${BUNDLE}/Contents/MacOS/${APP_NAME}"
cp assets/AppIcon.icns "${BUNDLE}/Contents/Resources/AppIcon.icns"
chmod +x "${BUNDLE}/Contents/MacOS/${APP_NAME}"
codesign --force --deep --sign - "${BUNDLE}" >/dev/null

cp README.md "${STAGE_DIR}/使用说明.md"
ditto -c -k --keepParent --sequesterRsrc "${STAGE_DIR}" "${ZIP_PATH}"

echo "bundle: ${BUNDLE}"
echo "zip:    ${ZIP_PATH}"
lipo -info "${BUNDLE}/Contents/MacOS/${APP_NAME}"
