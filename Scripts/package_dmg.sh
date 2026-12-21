#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../VERSION
source "${ROOT_DIR}/VERSION"
STAGE_DIR_ENV="${NOUS_STAGE_DIR:-${AGENTGAUGE_STAGE_DIR:-}}"
if [[ -n "${STAGE_DIR_ENV}" ]]; then
  [[ -d "${STAGE_DIR_ENV}/Nous.app" ]] && APP_PATH="${STAGE_DIR_ENV}/Nous.app" || APP_PATH="${STAGE_DIR_ENV}/AgentGauge.app"
elif [[ -d "/Applications/AgentGauge.app" ]]; then
  APP_PATH="/Applications/AgentGauge.app"
else
  APP_PATH="/Applications/Nous.app"
fi
OUT_DIR="${ROOT_DIR}/Website/downloads"
UPDATES_DIR="${ROOT_DIR}/Website/updates"

if [ ! -d "${APP_PATH}" ] || [ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "${APP_PATH}/Contents/Info.plist" 2>/dev/null || true)" != "com.kahlil.AgentGauge" ]; then
  echo "Error: valid Nous bundle not found at ${APP_PATH}. Run Scripts/build_app.sh first." >&2
  exit 1
fi

if [[ -e "${APP_PATH}/Contents/Resources/CabinetGrotesk-Variable.ttf" ]]; then
  echo "Error: rebuild without the local-only font before packaging a public update." >&2
  exit 1
fi

SHORT_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${APP_PATH}/Contents/Info.plist" 2>/dev/null || echo "${VERSION}")
BUILD_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "${APP_PATH}/Contents/Info.plist" 2>/dev/null || echo "${BUILD}")
DMG_NAME="Nous-v${SHORT_VERSION}-macOS.dmg"
DMG_PATH="${OUT_DIR}/${DMG_NAME}"
EVERGREEN_DMG_PATH="${OUT_DIR}/Nous-macOS.dmg"
OTA_ZIP_PATH="${OUT_DIR}/AgentGauge-macOS.zip"
VOL_NAME="Nous v${SHORT_VERSION}"

echo "Packaging ${APP_PATH} (version=${SHORT_VERSION}, build=${BUILD_VERSION})..."
codesign --verify --deep --strict "${APP_PATH}"

STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/nous-dmg-stage.XXXXXX")"
OTA_STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/nous-ota-stage.XXXXXX")"
cleanup() {
  rm -rf "${STAGE_DIR}" "${OTA_STAGE_DIR}"
}
trap cleanup EXIT

cp -R "${APP_PATH}" "${STAGE_DIR}/Nous.app"
ln -s /Applications "${STAGE_DIR}/Applications"

# One-click atomic helper inside DMG so legacy v1.1.0–v1.2.1 users can safely upgrade with rollback protection
cat > "${STAGE_DIR}/双击一键覆盖旧版.command" <<'HELPER'
#!/usr/bin/env bash
set -euo pipefail
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
EXPECTED_BID="com.kahlil.AgentGauge"
if [ -e "/Applications/AgentGauge.app" ] || [ -L "/Applications/AgentGauge.app" ]; then
  TARGET_APP="/Applications/AgentGauge.app"
else
  TARGET_APP="/Applications/Nous.app"
fi
if [ -e "${TARGET_APP}" ] || [ -L "${TARGET_APP}" ]; then
  EXISTING_BID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "${TARGET_APP}/Contents/Info.plist" 2>/dev/null || true)
  if [ -L "${TARGET_APP}" ] || [ "${EXISTING_BID}" != "${EXPECTED_BID}" ]; then
    echo "Refusing to overwrite foreign app at ${TARGET_APP} (${EXISTING_BID:-symlink/unknown})" >&2
    exit 1
  fi
fi
STAGE_APP="/Applications/.Nous.dmg-stage.$$.app"
cleanup() { rm -rf "${STAGE_APP}" 2>/dev/null || true; }
trap cleanup EXIT

echo "正在准备并校验新版 Nous..."
rm -rf "${STAGE_APP}" 2>/dev/null || true
cp -R "${SRC_DIR}/Nous.app" "${STAGE_APP}"
/usr/bin/xattr -cr "${STAGE_APP}" 2>/dev/null || true
codesign --verify --deep --strict "${STAGE_APP}"

echo "正在关闭旧版进程并原子替换安装..."
pkill -f "${TARGET_APP}/Contents/MacOS/AgentGauge" 2>/dev/null || true
sleep 0.4

SWAPPED=0
SWAP_HELPER="${STAGE_APP}/Contents/MacOS/AgentGaugeCleanup"
INSTALLED_HELPER="${TARGET_APP}/Contents/MacOS/AgentGaugeCleanup"
if [ -d "${TARGET_APP}" ]; then
  if [ -x "${SWAP_HELPER}" ] && "${SWAP_HELPER}" --atomic-swap "${STAGE_APP}" "${TARGET_APP}"; then
    SWAPPED=1
  else
    BACKUP_APP="/Applications/.AgentGauge.backup.$$.app"
    rm -rf "${BACKUP_APP}" 2>/dev/null || true
    if mv "${TARGET_APP}" "${BACKUP_APP}" && mv "${STAGE_APP}" "${TARGET_APP}"; then
      STAGE_APP="${BACKUP_APP}"
      SWAPPED=1
    else
      [ -d "${BACKUP_APP}" ] && [ ! -d "${TARGET_APP}" ] && mv "${BACKUP_APP}" "${TARGET_APP}" 2>/dev/null || true
      echo "❌ 替换安装失败，已保留原版本" >&2
      exit 1
    fi
  fi
else
  mv "${STAGE_APP}" "${TARGET_APP}"
fi

LAUNCH_OK=0
if /usr/bin/open -n "${TARGET_APP}"; then
  for _ in $(seq 1 25); do
    sleep 0.15
    if pgrep -f "${TARGET_APP}/Contents/MacOS/AgentGauge" >/dev/null 2>&1; then
      LAUNCH_OK=1
      break
    fi
  done
fi

if [ "${LAUNCH_OK}" -eq 1 ]; then
  rm -rf "${STAGE_APP}" 2>/dev/null || true
  echo "✅ 已成功升级并启动新版 Nous！（后续版本均支持应用内一键远程推送更新）"
  sleep 1.2
  exit 0
fi

echo "⚠️ 新版启动检测失败，正在自动回滚至原版本..." >&2
if [ "${SWAPPED}" -eq 1 ] && [ -d "${STAGE_APP}" ]; then
  if [ -x "${INSTALLED_HELPER}" ] && "${INSTALLED_HELPER}" --atomic-swap "${STAGE_APP}" "${TARGET_APP}"; then
    rm -rf "${STAGE_APP}" 2>/dev/null || true
  else
    FAILED_APP="/Applications/.AgentGauge.failed.$$.app"
    mv "${TARGET_APP}" "${FAILED_APP}" 2>/dev/null || true
    mv "${STAGE_APP}" "${TARGET_APP}" 2>/dev/null || true
    rm -rf "${FAILED_APP}" 2>/dev/null || true
  fi
  /usr/bin/open -n "${TARGET_APP}" 2>/dev/null || true
fi
exit 1
HELPER
chmod +x "${STAGE_DIR}/双击一键覆盖旧版.command"

mkdir -p "${OUT_DIR}" "${UPDATES_DIR}"
hdiutil detach "/Volumes/${VOL_NAME}" -force >/dev/null 2>&1 || true

# Remove stale versioned DMGs so repo/CDN stays lean while _redirects routes legacy filenames to Nous-macOS.dmg
find "${OUT_DIR}" -maxdepth 1 \( -name "Nous-v*-macOS.dmg" -o -name "AgentGauge-v*-macOS.dmg" \) ! -name "${DMG_NAME}" -delete 2>/dev/null || true
rm -f "${DMG_PATH}" "${EVERGREEN_DMG_PATH}" "${OTA_ZIP_PATH}" "${OUT_DIR}/AgentGauge-macOS.dmg"

# 1. Build verified UDZO Installer DMG + Evergreen alias copy
hdiutil create \
  -volname "${VOL_NAME}" \
  -srcfolder "${STAGE_DIR}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}"

hdiutil verify "${DMG_PATH}"
cp -f "${DMG_PATH}" "${EVERGREEN_DMG_PATH}"

# 2. Build OTA Auto-Update Archive (.zip preserving macOS symlinks & code signature)
cp -R "${APP_PATH}" "${OTA_STAGE_DIR}/AgentGauge.app"
ditto -c -k --sequesterRsrc --keepParent "${OTA_STAGE_DIR}/AgentGauge.app" "${OTA_ZIP_PATH}"
ZIP_SHA256=$(shasum -a 256 "${OTA_ZIP_PATH}" | awk '{print $1}')

# 3. Cryptographically sign OTA Manifest (`Website/updates/latest.json`) with Ed25519 Private Key
RELEASE_TITLE="v${SHORT_VERSION} · $(plutil -extract title raw -o - "${ROOT_DIR}/Resources/ReleaseNotes.json")"
NOTES_PATH="${APP_PATH}/Contents/Resources/ReleaseNotes.json" \
SHORT_VERSION="${SHORT_VERSION}" \
BUILD_VERSION="${BUILD_VERSION}" \
ZIP_SHA256="${ZIP_SHA256}" \
RELEASE_TITLE="${RELEASE_TITLE}" \
MANIFEST_OUT="${UPDATES_DIR}/latest.json" \
swift - <<'SWIFT'
import CryptoKit
import Foundation

let env = ProcessInfo.processInfo.environment
let version = env["SHORT_VERSION"]!
let build = Int(env["BUILD_VERSION"]!)!
let sha256 = (env["ZIP_SHA256"] ?? "").lowercased()
let title = env["RELEASE_TITLE"] ?? "v\(version)"
let outPath = env["MANIFEST_OUT"]!
let notes = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: env["NOTES_PATH"]!)))
guard !notes.isEmpty else { exit(1) }

let home = FileManager.default.homeDirectoryForCurrentUser.path
let keyPath = "\(home)/.config/agentgauge/release_ed25519.key"
guard let keyB64 = try? String(contentsOfFile: keyPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
      let keyData = Data(base64Encoded: keyB64),
      let privKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: keyData) else {
    fputs("Error: Missing Ed25519 signing key at \(keyPath)\n", stderr)
    exit(1)
}

let canonical = Data("AgentGauge-Update-v1|\(version)|\(build)|\(sha256)".utf8)
let sigData = try privKey.signature(for: canonical)
let sigB64 = sigData.base64EncodedString()

let iso = ISO8601DateFormatter()
let manifest: [String: Any] = [
    "version": version,
    "build": build,
    "publishedAt": iso.string(from: Date()),
    "urgency": "recommended",
    "title": title,
    "notes": notes,
    "zipUrl": "https://usage.komorebi.date/downloads/AgentGauge-macOS.zip",
    "fallbackZipUrl": "https://github.com/HazelKahlil/AgentGauge/releases/latest/download/AgentGauge-macOS.zip",
    "dmgUrl": "https://usage.komorebi.date/downloads/Nous-macOS.dmg",
    "sha256": sha256,
    "signature": sigB64
]

let jsonData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
try jsonData.write(to: URL(fileURLWithPath: outPath), options: .atomic)
print("Signed OTA manifest written to \(outPath) (sha256=\(sha256.prefix(16))...)")
SWIFT

ls -lh "${DMG_PATH}" "${EVERGREEN_DMG_PATH}" "${OTA_ZIP_PATH}" "${UPDATES_DIR}/latest.json"
