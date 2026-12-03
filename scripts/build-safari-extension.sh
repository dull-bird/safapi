#!/usr/bin/env bash
# Explicit opt-in research build only. Never registers/enables a Safari extension.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${1:-}"
[[ "$APP_BUNDLE" == "$ROOT_DIR/dist/SafaPi.app" ]] || { echo "Expected project dist/SafaPi.app" >&2; exit 2; }
EXT_NAME="SafaPiExtension"
EXT_BUNDLE_ID="com.dullbird.safari-pi.extension"
APPEX_BUNDLE="$APP_BUNDLE/Contents/PlugIns/${EXT_NAME}.appex"
VERSION="$(<"$ROOT_DIR/VERSION")"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUILD_CONFIG="${BUILD_CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
read -r -a BUILD_ARCHS <<< "${ARCHS:-$(uname -m)}"
for arch in "${BUILD_ARCHS[@]}"; do
    [[ "$arch" == arm64 || "$arch" == x86_64 ]] || { echo "Unsupported architecture" >&2; exit 1; }
done
ARCHS="${BUILD_ARCHS[*]}"
mkdir -p "$APPEX_BUNDLE/Contents/MacOS" "$APPEX_BUNDLE/Contents/Resources"
ICON_WORK="$(mktemp -d "$ROOT_DIR/dist/.safapi-extension.XXXXXX")"
trap 'rm -rf "$ICON_WORK"' EXIT
echo "==> Building $EXT_NAME Safari Web Extension ($BUILD_CONFIG)..."
EXT_OPT_FLAG="-O"
if [[ "$BUILD_CONFIG" == "debug" ]]; then
    EXT_OPT_FLAG="-Onone"
fi
EXT_ARCHS=()
if [[ -n "${ARCHS:-}" ]]; then
    EXT_ARCHS=("${BUILD_ARCHS[@]}")
else
    EXT_ARCHS=("$(uname -m)")
fi
EXT_SLICES=()
for arch in "${EXT_ARCHS[@]}"; do
    slice="$ICON_WORK/${EXT_NAME}-${arch}"
    xcrun swiftc \
        "$EXT_OPT_FLAG" \
        -parse-as-library \
        -module-name "$EXT_NAME" \
        -target "${arch}-apple-macos14.0" \
        -framework Foundation \
        -framework SafariServices \
        -Xlinker -e -Xlinker _NSExtensionMain \
        "$ROOT_DIR/Extension/SafaPiExtension/SafariWebExtensionHandler.swift" \
        -o "$slice"
    EXT_SLICES+=("$slice")
done
if [[ "${#EXT_SLICES[@]}" -gt 1 ]]; then
    lipo -create "${EXT_SLICES[@]}" -output "$APPEX_BUNDLE/Contents/MacOS/$EXT_NAME"
else
    cp "${EXT_SLICES[0]}" "$APPEX_BUNDLE/Contents/MacOS/$EXT_NAME"
fi
cp "$ROOT_DIR"/Extension/SafaPiExtension/Resources/* "$APPEX_BUNDLE/Contents/Resources/"
python3 - "$APPEX_BUNDLE/Contents/Resources/manifest.json" "$VERSION" <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
data = json.loads(p.read_text(encoding='utf-8'))
data['version'] = sys.argv[2]
p.write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
PY

cat > "$APPEX_BUNDLE/Contents/Info.plist" <<EXTPLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>SafaPi Safari 扩展</string>
    <key>CFBundleExecutable</key>
    <string>${EXT_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${EXT_BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SafaPi Safari 扩展</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.Safari.web-extension</string>
        <key>NSExtensionPrincipalClass</key>
        <string>SafariWebExtensionHandler</string>
    </dict>
</dict>
</plist>
EXTPLIST

find "$APPEX_BUNDLE" -type d -exec chmod 755 {} +
find "$APPEX_BUNDLE" -type f -exec chmod 644 {} +
chmod 755 "$APPEX_BUNDLE/Contents/MacOS/$EXT_NAME"
EXT_SIGN_OPTIONS=(--entitlements "$ROOT_DIR/Extension/SafaPiExtension/SafaPiExtension.entitlements")
if [[ "$SIGN_IDENTITY" != "-" ]]; then EXT_SIGN_OPTIONS+=(--options runtime); fi
codesign --force "${EXT_SIGN_OPTIONS[@]}" --sign "$SIGN_IDENTITY" "$APPEX_BUNDLE"
codesign --verify --strict "$APPEX_BUNDLE"
python3 - "$APPEX_BUNDLE" <<'PY'
import os, plistlib, subprocess, sys
entitlements = plistlib.loads(subprocess.run(['codesign','-d','--entitlements',':-',sys.argv[1]],check=True,capture_output=True).stdout)
assert entitlements.get('com.apple.security.app-sandbox') is True
expected_group = os.environ.get('SAFAPI_APP_GROUP', 'YOUR_TEAM_ID.com.dullbird.safari-pi')
assert entitlements.get('com.apple.security.application-groups') == [expected_group]
print('RESEARCH_EXTENSION_ENTITLEMENTS_OK; not registered or enabled')
PY
