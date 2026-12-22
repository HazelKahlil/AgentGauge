#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../VERSION
source "${ROOT_DIR}/VERSION"
# Keep the on-disk name stable for existing CLI shortcuts and signed OTA archives.
APP_NAME="AgentGauge"
DISPLAY_NAME="Nous"
BUNDLE_ID="com.kahlil.AgentGauge"
STAGE_DIR_ENV="${NOUS_STAGE_DIR:-${AGENTGAUGE_STAGE_DIR:-}}"
AGENTGAUGE_STAGE_DIR="${STAGE_DIR_ENV}"
INSTALL_DIR="${STAGE_DIR_ENV:-/Applications}"
if [[ -n "${STAGE_DIR_ENV}" ]]; then
  APP_BUNDLE="${INSTALL_DIR}/Nous.app"
elif [[ -e "/Applications/AgentGauge.app" || -L "/Applications/AgentGauge.app" ]]; then
  EXISTING_BID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "/Applications/AgentGauge.app/Contents/Info.plist" 2>/dev/null || true)
  [[ ! -L "/Applications/AgentGauge.app" && "${EXISTING_BID}" == "${BUNDLE_ID}" ]] || { echo "Error: /Applications/AgentGauge.app bundle ID mismatch (${EXISTING_BID})" >&2; exit 1; }
  APP_BUNDLE="/Applications/AgentGauge.app"
else
  if [[ -e "/Applications/Nous.app" || -L "/Applications/Nous.app" ]]; then
    EXISTING_BID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "/Applications/Nous.app/Contents/Info.plist" 2>/dev/null || true)
    [[ ! -L "/Applications/Nous.app" && "${EXISTING_BID}" == "${BUNDLE_ID}" ]] || { echo "Error: /Applications/Nous.app belongs to another product (${EXISTING_BID})" >&2; exit 1; }
  fi
  APP_BUNDLE="/Applications/Nous.app"
fi

cd "${ROOT_DIR}"
export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
ACTIVE_SDK_VER="$(xcrun --sdk macosx --show-sdk-version)"
echo "Building NousApp & NousCleanup (release, macOS SDK ${ACTIVE_SDK_VER})..."
swift build -c release --product NousApp -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "${ACTIVE_SDK_VER}"
swift build -c release --product NousCleanup -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "${ACTIVE_SDK_VER}"

BIN_DIR="$(swift build -c release --show-bin-path -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "${ACTIVE_SDK_VER}")"
BIN_PATH="${BIN_DIR}/NousApp"
CLEANUP_PATH="${BIN_DIR}/NousCleanup"

if [ ! -f "${BIN_PATH}" ] || [ ! -f "${CLEANUP_PATH}" ]; then
  echo "Error: Build outputs missing in ${BIN_DIR}"
  exit 1
fi

# Compile the catalog's current default before touching the installed app.
ICON_ROOT="$(mktemp -d "${BIN_DIR}/NousIcons.XXXXXX")"
trap 'rm -rf "${ICON_ROOT}"' EXIT
xcrun swift Scripts/build_nous_icons.swift "${ICON_ROOT}"
test -s "${ICON_ROOT}/AppIcon.icns"
ICON_INFO=""
if [[ "${ACTIVE_SDK_VER%%.*}" -ge 26 ]] && xcrun --find actool >/dev/null 2>&1; then
  ICON_OUTPUT="${ICON_ROOT}/compiled"
  mkdir -p "${ICON_OUTPUT}"
  xcrun actool "${ICON_ROOT}/AppIcon.icon" --compile "${ICON_OUTPUT}" \
    --app-icon AppIcon --platform macosx --target-device mac --minimum-deployment-target 14.0 \
    --output-format human-readable-text --output-partial-info-plist "${ICON_OUTPUT}/Info.plist"
  test -s "${ICON_OUTPUT}/Assets.car"
  ICON_INFO="<key>CFBundleIconName</key><string>AppIcon</string>"
fi

# Packaging a release in a fresh directory must not stop the running app.
if [[ -n "${AGENTGAUGE_STAGE_DIR:-}" ]]; then
  [[ -d "$INSTALL_DIR" && ! -e "$APP_BUNDLE" && ! -L "$APP_BUNDLE" ]] || exit 1
else
  pkill -f "${APP_BUNDLE}/Contents/MacOS/AgentGauge" || true
  sleep 0.4
  pkill -9 -f "${APP_BUNDLE}/Contents/MacOS/AgentGauge" || true
  sleep 0.2
  rm -rf "${APP_BUNDLE}"
fi
echo "Packaging ${APP_BUNDLE}..."
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${CLEANUP_PATH}" "${APP_BUNDLE}/Contents/MacOS/AgentGaugeCleanup"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/AgentGaugeCleanup"
ln -sfn "${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/Nous"
cp "${ICON_ROOT}/AppIcon.icns" "${ROOT_DIR}/Resources/"{AppIcon.svg,AppIconDark.svg} "${APP_BUNDLE}/Contents/Resources/"
cp -R "${ICON_ROOT}/NousIcons" "${APP_BUNDLE}/Contents/Resources/"
if [[ -n "${NOUS_LOCAL_CABINET_FONT:-}" ]]; then
  if [[ ! -f "${NOUS_LOCAL_CABINET_FONT}" ]]; then
    echo "ERROR: NOUS_LOCAL_CABINET_FONT not found: ${NOUS_LOCAL_CABINET_FONT}" >&2
    exit 1
  fi
  cp "${NOUS_LOCAL_CABINET_FONT}" "${APP_BUNDLE}/Contents/Resources/CabinetGrotesk-Variable.ttf"
else
  rm -f "${APP_BUNDLE}/Contents/Resources/CabinetGrotesk-Variable.ttf"
fi
if [[ -n "${ICON_INFO}" ]]; then
  cp "${ICON_OUTPUT}/Assets.car" "${APP_BUNDLE}/Contents/Resources/"
fi
if [ -d "${ROOT_DIR}/Resources/AgentIcons" ]; then
  cp -R "${ROOT_DIR}/Resources/AgentIcons" "${APP_BUNDLE}/Contents/Resources/AgentIcons"
fi
if [ -d "${ROOT_DIR}/Resources/MenuBarIcons" ]; then
  cp -R "${ROOT_DIR}/Resources/MenuBarIcons" "${APP_BUNDLE}/Contents/Resources/MenuBarIcons"
fi
if [ -d "${ROOT_DIR}/Resources/Countries" ]; then
  cp -R "${ROOT_DIR}/Resources/Countries" "${APP_BUNDLE}/Contents/Resources/Countries"
fi

cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    ${ICON_INFO}
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Keep the product name consistent for new and upgraded installations.
for locale in zh_CN zh-Hans zh-Hant en; do
  localization="${APP_BUNDLE}/Contents/Resources/${locale}.lproj"
  mkdir -p "${localization}"
  cat > "${localization}/InfoPlist.strings" <<EOF
"CFBundleDisplayName" = "${DISPLAY_NAME}";
"CFBundleName" = "${DISPLAY_NAME}";
EOF
done

# The public feed is generated only after the app is signed.
plutil -extract notes json -o "${APP_BUNDLE}/Contents/Resources/ReleaseNotes.json" "${ROOT_DIR}/Resources/ReleaseNotes.json"

# Prefer Apple Development cert so macOS TCC Accessibility permission persists across rebuilds
SIGN_ID=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 "Apple Development:" | sed -E 's/.*"([^"]+)".*/\1/' || true)
if [ -n "${SIGN_ID}" ]; then
  echo "Signing with stable identity: ${SIGN_ID}"
  codesign --force --deep --sign "${SIGN_ID}" --identifier "${BUNDLE_ID}" "${APP_BUNDLE}"
else
  echo "No Apple Development identity found; using ad-hoc signature"
  codesign --force --deep --sign - --identifier "${BUNDLE_ID}" "${APP_BUNDLE}"
fi
touch "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "Installed and verified: ${APP_BUNDLE}"
