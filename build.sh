#!/bin/zsh
# AppEraser build script.
#
#   ./build.sh          build build/AppEraser.app (universal binary)
#   ./build.sh test     build and run the scanner test suite
#   ./build.sh dmg      build the app, then package build/AppEraser-<ver>.dmg
#
# Set CODESIGN_IDENTITY to a "Developer ID Application: …" identity to sign
# for distribution; defaults to ad-hoc signing for local use.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="AppEraser"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
BUILD_DIR="build"
BUNDLE="$BUILD_DIR/$APP_NAME.app"
IDENTITY="${CODESIGN_IDENTITY:--}"
MIN_MACOS="13.0"

mkdir -p "$BUILD_DIR"

run_tests() {
    echo "==> Running scanner tests"
    swiftc -O Sources/Scanner.swift Tests/main.swift -o "$BUILD_DIR/scanner-tests"
    "$BUILD_DIR/scanner-tests"
    echo "==> All tests passed"
}

build_icon() {
    if [[ ! -f "$BUILD_DIR/AppIcon.icns" || "scripts/make-icon.swift" -nt "$BUILD_DIR/AppIcon.icns" ]]; then
        echo "==> Rendering app icon"
        rm -rf "$BUILD_DIR/AppIcon.iconset"
        swift scripts/make-icon.swift "$BUILD_DIR/AppIcon.iconset"
        iconutil -c icns "$BUILD_DIR/AppIcon.iconset" -o "$BUILD_DIR/AppIcon.icns"
    fi
}

build_app() {
    build_icon

    rm -rf "$BUNDLE"
    mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"

    echo "==> Compiling (arm64 + x86_64)"
    local bins=()
    for arch in arm64 x86_64; do
        swiftc -O -parse-as-library \
            -target "${arch}-apple-macos${MIN_MACOS}" \
            Sources/*.swift \
            -o "$BUILD_DIR/$APP_NAME-$arch"
        bins+=("$BUILD_DIR/$APP_NAME-$arch")
    done
    lipo -create "${bins[@]}" -output "$BUNDLE/Contents/MacOS/$APP_NAME"
    rm -f "${bins[@]}"

    cp Info.plist "$BUNDLE/Contents/Info.plist"
    cp "$BUILD_DIR/AppIcon.icns" "$BUNDLE/Contents/Resources/AppIcon.icns"

    echo "==> Signing ($IDENTITY)"
    codesign --force --options runtime -s "$IDENTITY" "$BUNDLE"
    codesign --verify --strict "$BUNDLE"

    echo "==> Built $BUNDLE ($(lipo -archs "$BUNDLE/Contents/MacOS/$APP_NAME"))"
}

build_dmg() {
    local dmg="$BUILD_DIR/$APP_NAME-$VERSION.dmg"
    local staging="$BUILD_DIR/dmg-staging"
    echo "==> Packaging $dmg"
    rm -rf "$staging" "$dmg"
    mkdir -p "$staging"
    cp -R "$BUNDLE" "$staging/"
    ln -s /Applications "$staging/Applications"
    hdiutil create -volname "$APP_NAME" -srcfolder "$staging" -ov -format UDZO -quiet "$dmg"
    rm -rf "$staging"
    echo "==> Created $dmg"
}

case "${1:-app}" in
    test) run_tests ;;
    app)  run_tests; build_app ;;
    dmg)  run_tests; build_app; build_dmg ;;
    *)    echo "usage: $0 [test|app|dmg]" >&2; exit 1 ;;
esac
