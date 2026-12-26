#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/MDPreviewer.app"
APPEX="$APP/Contents/PlugIns/MDQuickLook.appex"

INSTALL=false
MAKE_DMG=false
UNIVERSAL=false

for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=true ;;
        --dmg) MAKE_DMG=true ;;
        --universal) UNIVERSAL=true ;;
        -h|--help)
            echo "Usage: $0 [--install] [--dmg] [--universal]"
            echo "  --install    Install MDPreviewer.app to /Applications and enable Quick Look extension"
            echo "  --dmg        Package dist/MDPreviewer-<version>.dmg + .sha256 (notarizes if NOTARY_PROFILE is set)"
            echo "  --universal  Build universal binary (arm64 + x86_64)"
            echo "Env: VERSION, BUILD_NUMBER, SIGN_IDENTITY, NOTARY_PROFILE"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

VERSION="${VERSION:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"
BUILD_NUMBER="${BUILD_NUMBER:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$ROOT/Resources/App-Info.plist")}"

# Ensure pinned offline JS assets are present and verified.
"$ROOT/scripts/fetch-assets.sh"

# Resolve signing identity:
# - For --dmg: prefer Developer ID Application; otherwise ad-hoc (-) so DMGs never ship signed with a personal Apple Development cert.
# - For local build/--install: prefer Apple Development, then Developer ID, then ad-hoc (-).
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    if $MAKE_DMG; then
        SIGN_IDENTITY="$(printf '%s\n' "$IDENTITIES" | awk -F'"' '/Developer ID Application:/ {print $2; exit}')"
    else
        SIGN_IDENTITY="$(printf '%s\n' "$IDENTITIES" | awk -F'"' '/Apple Development:/ {print $2; exit}')"
        if [[ -z "${SIGN_IDENTITY:-}" ]]; then
            SIGN_IDENTITY="$(printf '%s\n' "$IDENTITIES" | awk -F'"' '/Developer ID Application:/ {print $2; exit}')"
        fi
    fi
    if [[ -z "${SIGN_IDENTITY:-}" ]]; then
        SIGN_IDENTITY="-"
    fi
fi

if [[ -n "${NOTARY_PROFILE:-}" && "$SIGN_IDENTITY" != Developer\ ID\ Application:* ]]; then
    echo "Error: NOTARY_PROFILE requires a 'Developer ID Application:' SIGN_IDENTITY (got: $SIGN_IDENTITY)" >&2
    exit 1
fi

mkdir -p "$DIST"

echo "Building release binaries (version $VERSION, universal=$UNIVERSAL)..."
if $UNIVERSAL; then
    swift build -c release --arch arm64 --arch x86_64 --package-path "$ROOT"
    BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --package-path "$ROOT" --show-bin-path)"
else
    swift build -c release --package-path "$ROOT"
    BIN_DIR="$(swift build -c release --package-path "$ROOT" --show-bin-path)"
fi

echo "Assembling $APP..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"

cp "$BIN_DIR/MDPreviewer" "$APP/Contents/MacOS/MDPreviewer"
cp "$ROOT/Resources/App-Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/THIRD_PARTY_LICENSES.md" "$APP/Contents/Resources/THIRD_PARTY_LICENSES.md"

# Store vendor JS once in the Quick Look extension bundle; the host app loads it from there via WebPreviewSupport.
cp "$BIN_DIR/MDQuickLook" "$APPEX/Contents/MacOS/MDQuickLook"
cp "$ROOT/Resources/Extension-Info.plist" "$APPEX/Contents/Info.plist"
cp "$ROOT/Resources/mermaid.min.js" "$APPEX/Contents/Resources/mermaid.min.js"
cp "$ROOT/Resources/highlight.min.js" "$APPEX/Contents/Resources/highlight.min.js"

# Stamp single-source VERSION / BUILD_NUMBER into both Info.plists so app and extension never drift.
for plist in "$APP/Contents/Info.plist" "$APPEX/Contents/Info.plist"; do
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$plist"
done

SIGN_ARGS=(--force --sign "$SIGN_IDENTITY" --entitlements "$ROOT/Resources/Sandbox.entitlements")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    SIGN_ARGS+=(--options runtime --timestamp)
fi

echo "Signing with: $SIGN_IDENTITY"
codesign "${SIGN_ARGS[@]}" "$APPEX"
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --strict "$APPEX"
codesign --verify --strict "$APP"
echo "Built and signed: $APP"

if $MAKE_DMG; then
    DMG_PATH="$DIST/MDPreviewer-${VERSION}.dmg"
    STAGING="$(mktemp -d)"
    trap 'rm -rf "$STAGING"' EXIT

    ditto "$APP" "$STAGING/MDPreviewer.app"
    ln -s /Applications "$STAGING/Applications"
    rm -f "$DMG_PATH" "${DMG_PATH}.sha256"
    hdiutil create -volname "MD Previewer" -srcfolder "$STAGING" -ov -format UDZO "$DMG_PATH" >/dev/null

    if [[ "$SIGN_IDENTITY" != "-" ]]; then
        codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG_PATH"
    fi
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        echo "Submitting $DMG_PATH for notarization..."
        xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG_PATH"
        xcrun stapler validate "$DMG_PATH"
    fi

    (cd "$DIST" && shasum -a 256 "$(basename "$DMG_PATH")" > "$(basename "$DMG_PATH").sha256")
    echo "Packaged DMG: $DMG_PATH"
fi

if $INSTALL; then
    TARGET="/Applications/MDPreviewer.app"
    EXT_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APPEX/Contents/Info.plist")"
    echo "Installing to $TARGET..."
    pkill -x MDPreviewer 2>/dev/null || true
    for _ in {1..30}; do
        pgrep -x MDPreviewer >/dev/null 2>&1 || break
        sleep 0.1
    done
    rm -rf "$TARGET"
    ditto "$APP" "$TARGET"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET"
    open -a "$TARGET"
    pluginkit -a "$TARGET/Contents/PlugIns/MDQuickLook.appex"
    pluginkit -e use -i "$EXT_ID"
    qlmanage -r
    killall QuickLookUIService 2>/dev/null || true
    echo "Installed and enabled $EXT_ID"
fi
