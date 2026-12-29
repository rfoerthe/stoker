#!/bin/bash
# ---------------------------------------------------------------------------
# Stoker: builds the app and, for a release, a signed and notarized DMG.
#
#   ./build.sh                        debug build, signed ad hoc for this Mac:
#                                     target/debug/Stoker.app
#   CONFIGURATION=release ./build.sh  optimized build: target/release/Stoker.app
#   ./build.sh --test [options]       run the tests; options go to "swift test",
#                                     for example --filter StopCommandTests
#   ./build.sh --dist                 clean release build for Apple Silicon (arm64),
#                                     signed, notarized and packed into
#                                     target/dist/Stoker-<version>.dmg
#   ./build.sh --dist --no-notarize   only build and sign the DMG
#   ./build.sh --dist --no-sign       only build the DMG (signed ad hoc)
#   ./build.sh --dist --install       also quit the running app, copy the new one to
#                                     /Applications and open it; can be combined with
#                                     --no-notarize or --no-sign
#   ./build.sh --clean                delete target with all apps, DMGs and caches
#                                     without building
#
# Environment variables for --dist:
#   SIGN_IDENTITY   "Developer ID Application: …" (default: first one found)
#   NOTARY_PROFILE  keychain profile for notarytool (default: general-notary)
#   INSTALL_DIR     target folder for --install (default: /Applications)
#
# Create the notary profile once with:
#   xcrun notarytool store-credentials general-notary --apple-id <id> --team-id <team>
# ---------------------------------------------------------------------------
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Stoker"
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-general-notary}"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"

usage() { sed -n '3,27p' build.sh | sed 's/^# \{0,1\}//'; }
step() { printf '\n==> %s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

# swiftpm <command> <build folder> [options]: keeps everything Swift writes in the folder
swiftpm() {
    local command="$1" folder="$2"
    shift 2
    mkdir -p "$folder/Modules"
    CLANG_MODULE_CACHE_PATH="$folder/Modules" swift "$command" --disable-sandbox \
        --cache-path "$folder/cache" --scratch-path "$folder" "$@"
}

if [ "${1:-}" = --test ]; then
    shift
    swiftpm test "$PWD/target/debug/swiftpm" "$@"
    exit
fi

MODE=app
DO_SIGN=1
DO_NOTARIZE=1
DO_INSTALL=0
for arg in "$@"; do
    case "$arg" in
        --dist) MODE=dist ;;
        --clean) MODE=clean ;;
        --no-notarize) DO_NOTARIZE=0 ;;
        --no-sign) DO_SIGN=0; DO_NOTARIZE=0 ;;
        --install) DO_INSTALL=1 ;;
        -h|--help) usage; exit ;;
        *) echo "Unknown option: $arg" >&2; usage >&2; exit 64 ;;
    esac
done
if [ "$MODE" = clean ] && [ "$#" -gt 1 ]; then echo "--clean cannot be combined with other options." >&2; exit 64; fi
if [ "$MODE" != dist ] && { [ "$DO_NOTARIZE" = 0 ] || [ "$DO_INSTALL" = 1 ]; }; then
    echo "--no-notarize, --no-sign and --install require --dist." >&2; exit 64
fi

if [ "$MODE" = clean ]; then
    # A plain "swift build" still creates .build.
    rm -rf target .build
    echo "Build folder deleted."
    exit
fi

# assemble <binary> <app bundle>
assemble() {
    mkdir -p "$2/Contents/MacOS" "$2/Contents/Resources"
    cp "$1" "$2/Contents/MacOS/"
    cp Info.plist "$2/Contents/"
    cp "$APP_NAME.icns" "$2/Contents/Resources/"
    cp -R Resources/*.lproj "$2/Contents/Resources/"
}

if [ "$MODE" = app ]; then
    CONFIGURATION="${CONFIGURATION:-debug}"
    case "$CONFIGURATION" in debug|release) ;; *) fail "CONFIGURATION must be debug or release." ;; esac
    OUT="target/$CONFIGURATION"
    swiftpm build "$PWD/$OUT/swiftpm" -c "$CONFIGURATION" -j 5
    assemble "$OUT/swiftpm/$CONFIGURATION/$APP_NAME" "$OUT/$APP_NAME.app"
    codesign --force --sign - "$OUT/$APP_NAME.app"
    step "Done: $OUT/$APP_NAME.app"
    exit
fi

# ── Distribution ─────────────────────────────────────────────────────────────
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
CARGO_VERSION="$(sed -n 's/^version *= *"\(.*\)"/\1/p' Cargo.toml | head -n1)"
[ "$VERSION" = "$CARGO_VERSION" ] || fail "Info.plist has version $VERSION, Cargo.toml has $CARGO_VERSION."
DIST="target/dist"
WORK="$DIST/work"
APP="$WORK/$APP_NAME.app"
DMG="$DIST/$APP_NAME-$VERSION.dmg"

# Check everything that can stop the release before the long build.
if [ "$DO_SIGN" = 1 ]; then
    if [ -z "$SIGN_IDENTITY" ]; then
        SIGN_IDENTITY="$(security find-identity -v -p codesigning \
            | sed -n 's/.*"\(Developer ID Application:.*\)"/\1/p' | head -n1)"
    fi
    [ -n "$SIGN_IDENTITY" ] || fail "No \"Developer ID Application\" certificate found. Set SIGN_IDENTITY or use --no-sign."
fi
if [ "$DO_NOTARIZE" = 1 ]; then
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
        || fail "The notary profile \"$NOTARY_PROFILE\" does not work. See ./build.sh --help, or use --no-notarize."
fi
if [ "$DO_INSTALL" = 1 ]; then
    [ -d "$INSTALL_DIR" ] && [ -w "$INSTALL_DIR" ] || fail "Cannot write to $INSTALL_DIR."
fi
# Finder would otherwise arrange an existing volume with the same name.
[ ! -d "/Volumes/$APP_NAME" ] || fail "/Volumes/$APP_NAME is mounted. Eject it first."

rm -rf "$WORK" "$DMG" "$DMG.sha256"
mkdir -p "$WORK"

# 1) Compile ------------------------------------------------------------------
step "Compiling for Apple Silicon (arm64)"
swiftpm build "$PWD/$WORK/swiftpm" -c release -j 5
BIN="$WORK/swiftpm/release/$APP_NAME"
[ "$(lipo -archs "$BIN")" = arm64 ] || fail "The program was not built for arm64."
# Such a library would only be found in the Xcode of this Mac.
if otool -L "$BIN" | grep -q '@rpath/'; then fail "The program depends on libraries that are not part of the bundle."; fi

# 2) App bundle ---------------------------------------------------------------
step "Assembling $APP_NAME.app $VERSION"
assemble "$BIN" "$APP"
# Every release compiles from scratch, so nothing needs these files again.
rm -rf "$WORK/swiftpm"
/usr/libexec/PlistBuddy -c "Set CFBundleVersion $VERSION" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# 3) Sign ---------------------------------------------------------------------
# The hardened runtime blocks Apple events without the entitlement. The app needs
# them to let Finder move global service files to the Trash and for the login items.
if [ "$DO_SIGN" = 1 ]; then
    step "Signing the app with: $SIGN_IDENTITY"
    codesign --force --options runtime --timestamp --entitlements "$APP_NAME.entitlements" --sign "$SIGN_IDENTITY" "$APP"
else
    step "Signing ad hoc (for this Mac only)"
    codesign --force --entitlements "$APP_NAME.entitlements" --sign - "$APP"
fi
codesign --verify --strict --verbose=2 "$APP"

# Submits a file to Apple and waits for the result.
notarize() {
    local file="$1" log="$2" id
    # Depending on its version, notarytool does not fail for "Invalid". Only the
    # status in the log is decisive.
    xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait | tee "$log" || true
    if ! grep -q "status: Accepted" "$log"; then
        id="$(sed -n 's/^ *id: \(.*\)$/\1/p' "$log" | head -n1)"
        fail "Apple did not accept $(basename "$file"). Details: xcrun notarytool log ${id:-<id>} --keychain-profile $NOTARY_PROFILE"
    fi
}

# Gatekeeper must recognize the file as notarized Developer ID software.
#   gatekeeper_check execute <app>   or   gatekeeper_check open <dmg>
gatekeeper_check() {
    local type="$1" file="$2" out
    local args=(--assess --type "$type" -vv)
    [ "$type" != open ] || args+=(--context context:primary-signature)
    if ! out="$(spctl "${args[@]}" "$file" 2>&1)" || [[ "$out" != *"source=Notarized Developer ID"* ]]; then
        printf '%s\n' "$out" >&2
        fail "Gatekeeper does not accept $(basename "$file") as notarized Developer ID software."
    fi
    printf '%s\n' "$out"
}

# 4) Notarize the app ---------------------------------------------------------
# The app gets its own ticket before it goes into the DMG, so its first launch
# also works offline.
if [ "$DO_NOTARIZE" = 1 ]; then
    step "Notarizing $APP_NAME.app (profile: $NOTARY_PROFILE), this can take a few minutes"
    ZIP="$WORK/$APP_NAME.zip"
    ditto -c -k --keepParent "$APP" "$ZIP"
    notarize "$ZIP" "$WORK/notary-app.log"
    rm -f "$ZIP"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    gatekeeper_check execute "$APP"
fi

# 5) DMG ----------------------------------------------------------------------
# Finder arranges the window of a writable image, which is compressed afterwards.
step "Creating $DMG"
STAGE="$WORK/dmg"
mkdir -p "$STAGE/.background"
swift tools/MakeDMGBackground.swift "$STAGE/.background/background.png" || fail "Could not create the DMG background."
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

MOUNT=""
detach_dmg() {
    [ -n "$MOUNT" ] || return 0
    hdiutil detach "$MOUNT" -quiet 2>/dev/null || hdiutil detach "$MOUNT" -force -quiet 2>/dev/null || true
    MOUNT=""
}
trap detach_dmg EXIT

# From macOS 27 on, "diskutil image" replaces hdiutil create and attach.
if diskutil image -h >/dev/null 2>&1; then
    RW="$WORK/rw.sparsebundle"
    create_rw() { diskutil image create from "$STAGE" "$RW" --format UDSB --volumeName "$APP_NAME"; }
    attach_rw() { diskutil image attach --nobrowse "$RW"; }
else
    RW="$WORK/rw.dmg"
    create_rw() { hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW"; }
    attach_rw() { hdiutil attach "$RW" -nobrowse; }
fi
out="$(create_rw 2>&1)" || { echo "$out" >&2; fail "Could not create the DMG."; }
out="$(attach_rw 2>&1)" || { echo "$out" >&2; fail "Could not mount the DMG."; }
MOUNT="$(printf '%s\n' "$out" | awk '/\/Volumes\// {print substr($0, index($0, "/Volumes/")); exit}')"
[ -n "$MOUNT" ] && [ -d "$MOUNT" ] || { echo "$out" >&2; fail "Could not find the mounted DMG."; }

step "Arranging the DMG window"
# Without permission to control Finder, the DMG stays valid but looks plain.
osascript <<APPLESCRIPT >/dev/null &
tell application "Finder"
    tell disk "$(basename "$MOUNT")"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        -- 600 × 400 pt background plus title and path bar
        set the bounds of container window to {200, 120, 800, 580}
        set theOptions to the icon view options of container window
        set arrangement of theOptions to not arranged
        set icon size of theOptions to 128
        set text size of theOptions to 13
        set background picture of theOptions to file ".background:background.png"
        set position of item "$APP_NAME.app" of container window to {150, 200}
        set position of item "Applications" of container window to {450, 200}
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT
STYLE_PID=$!
for _ in $(seq 1 25); do
    kill -0 "$STYLE_PID" 2>/dev/null || break
    sleep 1
done
if kill -0 "$STYLE_PID" 2>/dev/null; then
    kill "$STYLE_PID" 2>/dev/null || true
    wait "$STYLE_PID" 2>/dev/null || true
    echo "Note: Finder did not respond in time. The DMG window keeps its default layout." >&2
elif ! wait "$STYLE_PID"; then
    echo "Note: Could not arrange the DMG window. Is the terminal allowed to control Finder?" >&2
fi
sync
detach_dmg

step "Compressing $(basename "$DMG")"
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG" -quiet || fail "Could not compress the DMG."
rm -rf "$RW" "$STAGE"
[ "$DO_SIGN" = 0 ] || codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"

# 6) Notarize the DMG ---------------------------------------------------------
if [ "$DO_NOTARIZE" = 1 ]; then
    step "Notarizing $(basename "$DMG") (profile: $NOTARY_PROFILE), this can take a few minutes"
    notarize "$DMG" "$WORK/notary-dmg.log"
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
    gatekeeper_check open "$DMG"
fi

# Stapling changes the DMG, so the checksum comes last.
( cd "$DIST" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256" )

# 7) Install ------------------------------------------------------------------
# Asks every running copy to quit, wherever it was started from, and prints how
# many were running. This is a normal quit, so the app can ask about unsaved changes.
quit_running() {
    osascript -l JavaScript - "$BUNDLE_ID" "$1" <<'JXA'
ObjC.import("AppKit")
function run([id, quit]) {
    const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(id)
    if (quit === "quit") for (let i = 0; i < apps.count; i++) apps.objectAtIndex(i).terminate
    return apps.count
}
JXA
}

if [ "$DO_INSTALL" = 1 ]; then
    BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")"
    INSTALLED="$INSTALL_DIR/$APP_NAME.app"
    if [ "$(quit_running quit)" != 0 ]; then
        step "Quitting $APP_NAME (answer its dialog if it asks about unsaved changes)"
        for _ in $(seq 1 60); do
            [ "$(quit_running count)" != 0 ] || break
            sleep 1
        done
        # Never force it: the app may have unsaved changes or be controlling a service.
        [ "$(quit_running count)" = 0 ] \
            || fail "$APP_NAME is still running, so nothing was installed. Quit it and copy $APP to $INSTALL_DIR."
    fi

    step "Installing $INSTALLED"
    # Copy next to the target first, so a failed copy leaves the old app in place.
    NEW="$INSTALL_DIR/.$APP_NAME.app.new"
    rm -rf "$NEW"
    ditto "$APP" "$NEW"
    codesign --verify --strict "$NEW" || { rm -rf "$NEW"; fail "The copied app has no valid signature."; }
    rm -rf "$INSTALLED"
    mv "$NEW" "$INSTALLED"
    open "$INSTALLED"
fi

step "Done: $DMG"
