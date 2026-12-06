#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="SafaPi"
BUNDLE_ID="com.dullbird.safari-pi"
VERSION="$(<"$ROOT_DIR/VERSION")"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || { echo "Invalid version/build number" >&2; exit 1; }
BUILD_CONFIG="${BUILD_CONFIG:-release}"
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(python3 - <<'PY'
import re, subprocess
try:
    out = subprocess.run(['security', 'find-identity', '-v', '-p', 'codesigning'], capture_output=True, text=True, check=False).stdout
except Exception:
    out = ''
identities = re.findall(r'([0-9A-Fa-f]{40})\s+"([^"]+)"', out)
chosen = next((h for h, label in identities if label.startswith('Developer ID Application:')), None)
if chosen is None:
    chosen = next((h for h, label in identities if label.startswith('Apple Development:')), None)
print(chosen or '-')
PY
)"
fi
WITH_SAFARI_EXTENSION="${WITH_SAFARI_EXTENSION:-0}"
[[ "$WITH_SAFARI_EXTENSION" == 0 || "$WITH_SAFARI_EXTENSION" == 1 ]] || { echo "WITH_SAFARI_EXTENSION must be 0 or 1" >&2; exit 2; }
EXTENSION_BUNDLED=false
if [[ "$WITH_SAFARI_EXTENSION" == 1 ]]; then EXTENSION_BUNDLED=true; fi
SWIFT_FLAGS=()
if [[ -n "${SWIFT_EXTRA_ARGS:-}" ]]; then
    read -r -a SWIFT_FLAGS <<< "$SWIFT_EXTRA_ARGS"
fi

if [[ -n "${ARCHS:-}" ]]; then
    read -r -a BUILD_ARCHS <<< "$ARCHS"
    for arch in "${BUILD_ARCHS[@]}"; do
        [[ "$arch" == arm64 || "$arch" == x86_64 ]] || { echo "Unsupported architecture: $arch" >&2; exit 1; }
        SWIFT_FLAGS+=(--arch "$arch")
    done
fi

cd "$ROOT_DIR"

echo "==> Building $APP_NAME ($BUILD_CONFIG)..."
swift build ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} -c "$BUILD_CONFIG" --product "$APP_NAME"

BIN_PATH="$(swift build ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} -c "$BUILD_CONFIG" --show-bin-path)/$APP_NAME"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: built binary not found at $BIN_PATH" >&2
    exit 1
fi

APP_BUNDLE="$ROOT_DIR/dist/${APP_NAME}.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR"/Resources/safari-* "$APP_BUNDLE/Contents/Resources/"
cp "$ROOT_DIR/Resources/third-party-notices.txt" "$APP_BUNDLE/Contents/Resources/"
python3 "$ROOT_DIR/scripts/check-renderer-assets.py"
cp -R "$ROOT_DIR/Resources/Markdown" "$APP_BUNDLE/Contents/Resources/Markdown"
cp -R "$ROOT_DIR/Resources/SitePacks" "$APP_BUNDLE/Contents/Resources/SitePacks"
chmod 755 "$APP_BUNDLE/Contents/Resources/SitePacks"
chmod 644 "$APP_BUNDLE/Contents/Resources/SitePacks"/*
ICON_WORK="$(mktemp -d "$ROOT_DIR/dist/.safapi-icon.XXXXXX")"
trap 'rm -rf "$ICON_WORK"' EXIT
swift "$ROOT_DIR/scripts/make-icon.swift" "$ICON_WORK/SafaPi.iconset"
iconutil -c icns "$ICON_WORK/SafaPi.iconset" -o "$APP_BUNDLE/Contents/Resources/SafaPi.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>SafaPiSafariExtensionBundled</key>
    <${EXTENSION_BUNDLED}/>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>SafaPi.icns</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>SafaPi 感知当前标签、按设置读取网页和字幕，并按你的要求定位原文、填写草稿与管理标签；不会自动发送邮件或提交表单。</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>${BUNDLE_ID}</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>safapi</string>
                <string>safari-pi</string>
            </array>
        </dict>
    </array>
    <key>NSServices</key>
    <array>
        <dict>
            <key>NSMenuItem</key>
            <dict>
                <key>default</key>
                <string>加入 SafaPi 对话</string>
            </dict>
            <key>NSMessage</key>
            <string>addSelectionToChat</string>
            <key>NSPortName</key>
            <string>SafaPi</string>
            <key>NSSendTypes</key>
            <array>
                <string>NSStringPboardType</string>
                <string>public.utf8-plain-text</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

# Normalize artifact modes even when new source resources were created under umask077.
find "$APP_BUNDLE" -type d -exec chmod 755 {} +
find "$APP_BUNDLE" -type f -exec chmod 644 {} +
chmod 755 "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
HOST_ENTITLEMENTS="$ROOT_DIR/Resources/SafaPi.entitlements"
if [[ "$WITH_SAFARI_EXTENSION" == 1 ]]; then
    echo "==> Explicit optional Safari extension research build (not required for core features)"
    BUILD_CONFIG="$BUILD_CONFIG" BUILD_NUMBER="$BUILD_NUMBER" SIGN_IDENTITY="$SIGN_IDENTITY" \
        ARCHS="${ARCHS:-$(uname -m)}" bash "$ROOT_DIR/scripts/build-safari-extension.sh" "$APP_BUNDLE"
    HOST_ENTITLEMENTS="$ROOT_DIR/Extension/SafaPiExtension/SafaPiHost.entitlements"
fi

echo "==> Signing $APP_BUNDLE (identity: $SIGN_IDENTITY; Safari extension: $EXTENSION_BUNDLED)..."
APP_SIGN_OPTIONS=(--entitlements "$HOST_ENTITLEMENTS")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    APP_SIGN_OPTIONS+=(--options runtime)
else
    echo "WARNING: ad-hoc local build; not Developer ID/notarized distribution." >&2
fi
# Do not --deep sign the host: preserve separate entitlements in an explicitly requested research .appex.
codesign --force "${APP_SIGN_OPTIONS[@]}" --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
python3 - "$APP_BUNDLE" "$WITH_SAFARI_EXTENSION" <<'PY'
import os, pathlib, plistlib, subprocess, sys
app = pathlib.Path(sys.argv[1])
research = sys.argv[2] == '1'
expected_group = os.environ.get('SAFAPI_APP_GROUP', 'YOUR_TEAM_ID.com.dullbird.safari-pi')
info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
entitlements = plistlib.loads(subprocess.run(['codesign','-d','--entitlements',':-',str(app)],check=True,capture_output=True).stdout)
assert info['SafaPiSafariExtensionBundled'] is research
assert entitlements.get('com.apple.security.automation.apple-events') is True
if research:
    assert entitlements.get('com.apple.security.application-groups') == [expected_group]
    assert (app/'Contents/PlugIns/SafaPiExtension.appex').is_dir()
else:
    assert 'com.apple.security.application-groups' not in entitlements
    assert not (app/'Contents/PlugIns').exists()
print('BUILD_MODE_OK', 'explicit-extension-research' if research else 'plugin-free', 'entitlements and bundle layout verified')
PY

echo "==> Built: $APP_BUNDLE"
