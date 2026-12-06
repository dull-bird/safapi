#!/usr/bin/env bash
# Self-contained packaging tools only; no downloads, credentials, or publishing.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(<"$ROOT_DIR/VERSION")"
[[ $# -eq 0 || ( $# -eq 1 && "$1" == "--skip-build" ) ]] || { echo "Usage: $0 [--skip-build]" >&2; exit 2; }
if [[ "${1:-}" != "--skip-build" ]]; then
    ARCHS="${ARCHS:-arm64 x86_64}" "$ROOT_DIR/scripts/build-app.sh"
elif [[ $# -ne 1 ]]; then
    echo "Usage: $0 [--skip-build]" >&2; exit 2
fi
APP="$ROOT_DIR/dist/SafaPi.app"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")" == "$VERSION" ]] || { echo 'Version mismatch' >&2; exit 1; }
codesign --verify --deep --strict "$APP"
ARCH_LIST="$(lipo -archs "$APP/Contents/MacOS/SafaPi")"
if [[ "$ARCH_LIST" == *arm64* && "$ARCH_LIST" == *x86_64* ]]; then ARCH_NAME=universal
elif [[ "$ARCH_LIST" == arm64 || "$ARCH_LIST" == x86_64 ]]; then ARCH_NAME="$ARCH_LIST"
else echo "Unexpected binary architectures: $ARCH_LIST" >&2; exit 1; fi
WORK="$(mktemp -d "$ROOT_DIR/dist/.safapi-dmg.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/image"
ditto "$APP" "$WORK/image/SafaPi.app"
ln -s /Applications "$WORK/image/Applications"
cp "$ROOT_DIR/Resources/third-party-notices.txt" "$WORK/image/Third Party Notices.txt"
printf 'SafaPi %s — Native AI Reading Sidebar for Safari (Open Source, MIT)\n\n' "$VERSION" > "$WORK/image/Read Me.txt"
cat >> "$WORK/image/Read Me.txt" <<'README'
Install:
Drag SafaPi.app into Applications. For unsigned ad-hoc open-source builds, run once in Terminal before launching:
  xattr -cr /Applications/SafaPi.app
Quit any running previous version before replacing; your local settings and history remain untouched.

Backends & Isolation:
- Connects to Antigravity (AGY), Pi, Claude Code (ACP), Codex (ACP), and Kimi CLI.
- Choose System CLI, SafaPi Managed Isolated Install (npm --prefix inside ~/Library/Application Support/SafariPi/runtimes/), or a custom binary path per backend.
- Toggle Config Isolation per backend between Shared Read-Only (never modifies global CLI settings) and Fully Isolated Profile (~/Library/Application Support/SafariPi/profiles/).
- This release DMG contains NO pre-installed CLIs, NO accounts, NO API keys, NO browsing history, and NO personal data.

macOS Permissions:
- Default builds are plugin-free (no Safari web extension included or enabled).
- Grant Automation -> Safari when prompted; enable Safari -> Settings -> Developer -> Allow JavaScript from Apple Events for page reading, highlights, translation, and selection pills.
- Grant Accessibility if you want window docking, resizing, and automatic Safari native Tab Group detection.
- Optional direct web search (`web_search` / `web_read`): configure `EXA_API_KEY` and/or `BRAVE_API_KEY`.

Note: Ad-hoc signed open-source builds are not Apple notarized. Configure your own Developer ID & notarization before custom enterprise redistribution.
README
OUT="$ROOT_DIR/dist/SafaPi-$VERSION-$ARCH_NAME.dmg"
hdiutil create -volname "SafaPi $VERSION" -srcfolder "$WORK/image" -fs HFS+ -format UDZO -ov "$WORK/package.dmg"
hdiutil verify "$WORK/package.dmg"
mv -f "$WORK/package.dmg" "$OUT"
(cd "$ROOT_DIR/dist" && shasum -a 256 "$(basename "$OUT")" > "$(basename "$OUT").sha256")
echo "DMG_READY $OUT"
