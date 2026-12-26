#!/usr/bin/env bash
set -euo pipefail

APP_NAME="G300sConfig"
SRC_FILE="G300sConfig.swift"
# No argument builds for this Mac. "./build.sh x86_64" builds for Intel, "./build.sh arm64" for Apple Silicon.
HOST_ARCH="$(uname -m)"
ARCH="${1:-$HOST_ARCH}"
case "${ARCH}" in
  arm64|x86_64) APP_BUNDLE="${APP_NAME}.app" ;;
  *) echo "Error: unknown architecture ${ARCH} (use arm64 or x86_64)" >&2; exit 1 ;;
esac
if [[ "${ARCH}" != "${HOST_ARCH}" ]]; then APP_BUNDLE="${APP_NAME}-${ARCH}.app"; fi
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
BUNDLE_ID="local.g300s.config"
TARGET_ARCH="${ARCH}-apple-macos14.0"

if [[ ! -f "${SRC_FILE}" ]]; then
  echo "Error: ${SRC_FILE} not found in $(pwd)" >&2
  exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Error: swiftc not found. Install Xcode Command Line Tools with: xcode-select --install" >&2
  exit 1
fi

echo "Building ${APP_BUNDLE} for ${TARGET_ARCH}..."

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp AppIcon.icns "${RESOURCES_DIR}/"

swiftc \
  -O \
  -swift-version 5 \
  -parse-as-library \
  -target "${TARGET_ARCH}" \
  -framework SwiftUI \
  -framework AppKit \
  -framework IOKit \
  -framework ServiceManagement \
  -framework Foundation \
  -framework UniformTypeIdentifiers \
  "${SRC_FILE}" \
  -o "${MACOS_DIR}/${APP_NAME}"

chmod +x "${MACOS_DIR}/${APP_NAME}"

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>ar</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleExecutable</key>
  <string>${APP_NAME}</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
EOF

# A cross-built binary may not run here, so only test native builds.
if [[ "${ARCH}" == "${HOST_ARCH}" ]]; then
  "${MACOS_DIR}/${APP_NAME}" --selftest
fi

# Ad-hoc sign so macOS tracks Input Monitoring permission cleanly for the bundle ID.
if command -v codesign >/dev/null 2>&1; then
  codesign --force --sign - "${APP_BUNDLE}"
fi

# Strip quarantine attribute if present.
if command -v xattr >/dev/null 2>&1; then
  xattr -cr "${APP_BUNDLE}" || true
fi

echo "Done: $(pwd)/${APP_BUNDLE}"
echo "Move it to /Applications before granting Input Monitoring so its path stays stable."
