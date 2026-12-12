#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/kkTools.app"
LEGACY_APP_BUNDLE="$BUILD_DIR/kkTool.app"
APP_MACOS="$APP_BUNDLE/Contents/MacOS"
APP_RESOURCES="$APP_BUNDLE/Contents/Resources"
APP_PLUGINS="$APP_BUNDLE/Contents/PlugIns"
APPEX_BUNDLE="$APP_PLUGINS/kkToolsFinder.appex"
APPEX_MACOS="$APPEX_BUNDLE/Contents/MacOS"

INSTALL=0
RELAUNCH=0
NO_RELAUNCH=0
DEBUG_BUILD=0
REGEN_ICON=0
MCP_ONLY=0
NO_SIGN=0
PACKAGE=0

for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=1 ;;
        --relaunch) RELAUNCH=1 ;;
        --no-relaunch) NO_RELAUNCH=1 ;;
        --debug) DEBUG_BUILD=1 ;;
        --regen-icon) REGEN_ICON=1 ;;
        --mcp-only) MCP_ONLY=1 ;;
        --no-sign) NO_SIGN=1 ;;
        --package) PACKAGE=1 ;;
        -h|--help)
            echo "Usage: Scripts/build.sh [--install] [--relaunch] [--no-relaunch] [--debug] [--regen-icon] [--mcp-only] [--no-sign] [--package]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

OPT_FLAG="-O"
if [[ "$DEBUG_BUILD" -eq 1 ]]; then
    OPT_FLAG="-Onone"
fi

# Resolve codesigning identity (env KKTOOLS_SIGN_IDENTITY -> Developer ID -> Apple Development -> ad-hoc)
pick_signing_identity() {
    if [[ -n "${KKTOOLS_SIGN_IDENTITY:-}" ]]; then
        echo "$KKTOOLS_SIGN_IDENTITY"
        return
    fi
    local identities dev_id apple_dev
    identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    dev_id="$(echo "$identities" | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n 1 || true)"
    if [[ -n "$dev_id" ]]; then
        echo "$dev_id"
        return
    fi
    apple_dev="$(echo "$identities" | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -n 1 || true)"
    if [[ -n "$apple_dev" ]]; then
        echo "$apple_dev"
        return
    fi
    echo "-"
}

SIGN_ID="-"
if [[ "$NO_SIGN" -eq 0 ]]; then
    SIGN_ID="$(pick_signing_identity)"
fi

SIGN_RUNTIME_ARGS=()
if [[ "$SIGN_ID" == Developer\ ID\ Application:* ]]; then
    SIGN_RUNTIME_ARGS=(--options runtime --timestamp=none)
fi

echo "==> kkTools build (opt=$OPT_FLAG, sign='$SIGN_ID')"
mkdir -p "$BUILD_DIR"

# 1. Build standalone MCP stdio bridge binary (`kktool-mcp` + symlink `kktools-mcp`)
echo "==> Compiling kktool-mcp..."
mkdir -p "$APP_MACOS" "$APP_RESOURCES" "$APP_PLUGINS"
swiftc \
    -swift-version 5 \
    -target arm64-apple-macosx14.0 \
    "$OPT_FLAG" \
    -warnings-as-errors \
    -framework Foundation \
    "$ROOT_DIR/Sources/MCPBridge/main.swift" \
    -o "$APP_MACOS/kktool-mcp"
ln -sf "kktool-mcp" "$APP_MACOS/kktools-mcp"

if [[ "$MCP_ONLY" -eq 1 ]]; then
    codesign --force --sign "$SIGN_ID" ${SIGN_RUNTIME_ARGS[@]+"${SIGN_RUNTIME_ARGS[@]}"} "$APP_MACOS/kktool-mcp"
    echo "==> Built kktool-mcp at $APP_MACOS/kktool-mcp"
    exit 0
fi

# 2. Generate app icon if missing or requested
ICON_PATH="$ROOT_DIR/Resources/kkTool.icns"
if [[ ! -f "$ICON_PATH" || "$REGEN_ICON" -eq 1 ]]; then
    echo "==> Generating kkTool.icns..."
    swift "$ROOT_DIR/Scripts/generate_icon.swift" "$ICON_PATH"
fi

# 3. Collect all Swift sources for main kkTool binary (including Sources/Core/*.swift)
SWIFT_FILES=()
while IFS= read -r -d '' file; do
    SWIFT_FILES+=("$file")
done < <(find "$ROOT_DIR/Sources/Core" "$ROOT_DIR/Sources/Modules" "$ROOT_DIR/Sources/UI" -type f -name '*.swift' -print0 2>/dev/null | sort -z)

if [[ "${#SWIFT_FILES[@]}" -eq 0 ]]; then
    echo "Error: No Swift source files found under Sources/{Core,Modules,UI}" >&2
    exit 1
fi

echo "==> Compiling kkTools main binary (${#SWIFT_FILES[@]} Swift files)..."
swiftc \
    -swift-version 5 \
    -target arm64-apple-macosx14.0 \
    "$OPT_FLAG" \
    -warnings-as-errors \
    -lsqlite3 \
    -framework Foundation \
    -framework AppKit \
    -framework SwiftUI \
    -framework Combine \
    -framework Carbon \
    -framework Network \
    -framework IOKit \
    -framework CoreAudio \
    -framework CoreMediaIO \
    -framework EventKit \
    -framework Vision \
    -framework ScreenCaptureKit \
    -framework ServiceManagement \
    -framework ApplicationServices \
    -framework CoreGraphics \
    -framework QuartzCore \
    -framework UniformTypeIdentifiers \
    -framework FinderSync \
    "${SWIFT_FILES[@]}" \
    -o "$APP_MACOS/kkTools"

# Remove any legacy kkTool executable left from previous builds in build/
rm -f "$APP_MACOS/kkTool"

# 4. Copy Info.plist & Icon
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ICON_PATH" "$APP_RESOURCES/kkTool.icns"

# 5. Compile FinderSync Extension (`kkToolsFinder.appex`) if present
FINDER_SWIFT_FILES=()
if [[ -d "$ROOT_DIR/Sources/FinderSync" ]]; then
    while IFS= read -r -d '' file; do
        FINDER_SWIFT_FILES+=("$file")
    done < <(find "$ROOT_DIR/Sources/FinderSync" -type f -name '*.swift' -print0 | sort -z)
fi

if [[ "${#FINDER_SWIFT_FILES[@]}" -gt 0 ]]; then
    echo "==> Compiling kkToolsFinder.appex (${#FINDER_SWIFT_FILES[@]} Swift files)..."
    rm -rf "$APP_PLUGINS/kkToolFinder.appex" "$APPEX_BUNDLE"
    mkdir -p "$APPEX_MACOS"
    MACOS_SDK="$(xcrun --sdk macosx --show-sdk-path)"
    swiftc \
        -sdk "$MACOS_SDK" \
        -swift-version 5 \
        -target arm64-apple-macosx14.0 \
        "$OPT_FLAG" \
        -warnings-as-errors \
        -module-name kkToolsFinder \
        -application-extension \
        -parse-as-library \
        -Xlinker -e -Xlinker _NSExtensionMain \
        -framework Foundation \
        -framework AppKit \
        -framework FinderSync \
        "${FINDER_SWIFT_FILES[@]}" \
        -o "$APPEX_MACOS/kkToolsFinder"

    cp "$ROOT_DIR/Sources/FinderSync/Info.plist" "$APPEX_BUNDLE/Contents/Info.plist"
else
    echo "==> Skipping kkToolsFinder.appex (Sources/FinderSync/*.swift not found)"
fi

# 6. Inside-out Code Signing
echo "==> Signing bundle inside-out with '$SIGN_ID'..."
if [[ -d "$APPEX_BUNDLE" ]]; then
    FINDER_ENT="$ROOT_DIR/Sources/FinderSync/FinderSync.entitlements"
    if [[ -f "$FINDER_ENT" ]]; then
        codesign --force --sign "$SIGN_ID" ${SIGN_RUNTIME_ARGS[@]+"${SIGN_RUNTIME_ARGS[@]}"} --entitlements "$FINDER_ENT" "$APPEX_BUNDLE"
    else
        codesign --force --sign "$SIGN_ID" ${SIGN_RUNTIME_ARGS[@]+"${SIGN_RUNTIME_ARGS[@]}"} "$APPEX_BUNDLE"
    fi
fi

codesign --force --sign "$SIGN_ID" ${SIGN_RUNTIME_ARGS[@]+"${SIGN_RUNTIME_ARGS[@]}"} "$APP_MACOS/kktool-mcp"
codesign --force --sign "$SIGN_ID" ${SIGN_RUNTIME_ARGS[@]+"${SIGN_RUNTIME_ARGS[@]}"} --entitlements "$ROOT_DIR/Resources/kkTool.entitlements" "$APP_BUNDLE"

echo "==> Verifying signature..."
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "==> Build succeeded: $APP_BUNDLE"

if [[ "$PACKAGE" -eq 1 ]]; then
    APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist" 2>/dev/null || echo '1.7.0')"
    DMG_NAME="kkTools-v${APP_VERSION}-arm64.dmg"
    DMG_PATH="$BUILD_DIR/$DMG_NAME"
    DMG_STAGE="$BUILD_DIR/dmg-stage"
    rm -rf "$DMG_STAGE" "$DMG_PATH"
    mkdir -p "$DMG_STAGE"
    ditto "$APP_BUNDLE" "$DMG_STAGE/kkTools.app"
    ln -s /Applications "$DMG_STAGE/Applications"
    echo "==> Packaging release DMG: $DMG_PATH..."
    hdiutil create -volname "kkTools" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
    rm -rf "$DMG_STAGE"
    if [[ "$SIGN_ID" != "-" ]]; then
        echo "==> Signing DMG with '$SIGN_ID'..."
        codesign --force --sign "$SIGN_ID" --timestamp=none "$DMG_PATH"
        codesign --verify --verbose=2 "$DMG_PATH"
    fi
    DMG_SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
    DMG_SIZE="$(stat -f%z "$DMG_PATH")"
    echo "==> Packaged $DMG_NAME (size=${DMG_SIZE} bytes, sha256=${DMG_SHA256})"
fi

# 7. Optional Install to /Applications + FinderSync registration + clean relaunch
if [[ "$INSTALL" -eq 1 ]]; then
    echo "==> Installing to /Applications/kkTools.app..."
    for proc_name in kkTool kkTools; do
        if pgrep -u "$UID" -x "$proc_name" >/dev/null 2>&1; then
            pkill -TERM -u "$UID" -x "$proc_name" 2>/dev/null || true
            for _ in 1 2 3 4 5 6 7 8 9 10; do
                if ! pgrep -u "$UID" -x "$proc_name" >/dev/null 2>&1; then
                    break
                fi
                sleep 0.15
            done
            if pgrep -u "$UID" -x "$proc_name" >/dev/null 2>&1; then
                pkill -9 -u "$UID" -x "$proc_name" 2>/dev/null || true
                sleep 0.1
            fi
        fi
    done

    # Terminate any old/new FinderSync workers and unregister legacy & build copies BEFORE installing /Applications/kkTools.app
    pkill -u "$UID" -f "kkToolFinder.appex/Contents/MacOS/kkToolFinder" 2>/dev/null || true
    pkill -u "$UID" -f "kkToolsFinder.appex/Contents/MacOS/kkToolsFinder" 2>/dev/null || true
    pluginkit -r "/Applications/kkTool.app/Contents/PlugIns/kkToolFinder.appex" 2>/dev/null || true
    pluginkit -r "$LEGACY_APP_BUNDLE/Contents/PlugIns/kkToolFinder.appex" 2>/dev/null || true
    pluginkit -r "$APP_BUNDLE/Contents/PlugIns/kkToolsFinder.appex" 2>/dev/null || true
    pluginkit -r "$APP_BUNDLE/Contents/PlugIns/kkToolFinder.appex" 2>/dev/null || true

    LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    if [[ -x "$LSREGISTER" ]]; then
        "$LSREGISTER" -u "/Applications/kkTool.app" 2>/dev/null || true
        "$LSREGISTER" -u "$LEGACY_APP_BUNDLE" 2>/dev/null || true
        "$LSREGISTER" -u "$APP_BUNDLE" 2>/dev/null || true
    fi

    rm -rf "/Applications/kkTool.app" "$LEGACY_APP_BUNDLE"
    DST_APP="/Applications/kkTools.app"
    STAGE_APP="/Applications/kkTools.app.new.$$"
    BAK_APP="/Applications/kkTools.app.bak.$$"
    rm -rf "$STAGE_APP" "$BAK_APP"
    if ! ditto "$APP_BUNDLE" "$STAGE_APP"; then
        rm -rf "$STAGE_APP"
        echo "Error: Failed to stage $APP_BUNDLE to $STAGE_APP" >&2
        exit 1
    fi
    if [[ -d "$DST_APP" ]]; then
        mv "$DST_APP" "$BAK_APP"
    fi
    if mv "$STAGE_APP" "$DST_APP"; then
        rm -rf "$BAK_APP"
    else
        rm -rf "$STAGE_APP"
        if [[ -d "$BAK_APP" ]]; then
            mv "$BAK_APP" "$DST_APP" || true
        fi
        echo "Error: Failed to swap $DST_APP into place (rolled back)" >&2
        exit 1
    fi

    if [[ -x "$LSREGISTER" ]]; then
        "$LSREGISTER" -u "$APP_BUNDLE" 2>/dev/null || true
        "$LSREGISTER" -f "/Applications/kkTools.app" || true
    fi
    pluginkit -r "$APP_BUNDLE/Contents/PlugIns/kkToolsFinder.appex" 2>/dev/null || true

    INSTALLED_APPEX="/Applications/kkTools.app/Contents/PlugIns/kkToolsFinder.appex"
    if [[ -d "$INSTALLED_APPEX" ]]; then
        pluginkit -a "$INSTALLED_APPEX" || true

        finder_ext_copies() {
            local fpid
            fpid="$(pgrep -xU "$UID" Finder | head -n 1 || true)"
            [[ -n "$fpid" ]] || { echo 0; return; }
            launchctl print "pid/$fpid" 2>/dev/null | grep -cE "^[[:space:]]+[1-9][0-9]*[[:space:]]+-[[:space:]]+com\.kang\.kktool\.findersync\.[0-9A-F-]+$" || true
        }

        echo "==> Handshaking kkToolsFinder.appex with Finder..."
        CONNECTED_COPIES=0
        for attempt in 1 2 3 4 5; do
            pkill -u "$UID" -f "kkToolFinder.appex/Contents/MacOS/kkToolFinder" 2>/dev/null || true
            pkill -u "$UID" -f "kkToolsFinder.appex/Contents/MacOS/kkToolsFinder" 2>/dev/null || true
            pluginkit -e ignore -i com.kang.kktool.findersync 2>/dev/null || true
            sleep 0.35
            pluginkit -e use -i com.kang.kktool.findersync 2>/dev/null || true
            sleep 0.9
            CONNECTED_COPIES="$(finder_ext_copies)"
            if [[ "$CONNECTED_COPIES" -eq 1 ]]; then
                echo "==> kkToolsFinder actively connected to Finder (attempt $attempt, copies=1)"
                break
            fi
        done
        if [[ "$CONNECTED_COPIES" -ne 1 ]]; then
            echo "==> Warning: kkToolsFinder copies in Finder = $CONNECTED_COPIES (expected 1)"
        fi
    fi
    echo "==> Installed /Applications/kkTools.app"
fi

if [[ ( "$INSTALL" -eq 1 || "$RELAUNCH" -eq 1 ) && "$NO_RELAUNCH" -eq 0 ]]; then
    if [[ -d "/Applications/kkTools.app" ]]; then
        echo "==> Relaunching /Applications/kkTools.app..."
        open -g -a "/Applications/kkTools.app" || true
    elif [[ -d "$APP_BUNDLE" && "$RELAUNCH" -eq 1 ]]; then
        echo "==> Relaunching $APP_BUNDLE..."
        open -g -a "$APP_BUNDLE" || true
    fi
fi
