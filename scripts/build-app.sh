#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
FEED_URL="${FEED_URL:-https://github.com/raihankhan-rk/veil/releases/latest/download/appcast.xml}"
PUBLIC_ED_KEY="${PUBLIC_ED_KEY:-owW33n51moZz4XzBMGpw5k6ipx1rmdreFEuqtmit05I=}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/dist}"
APP_BUNDLE="$OUT_DIR/Veil.app"

echo "==> Building Veil v$VERSION (build $BUILD_NUMBER)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$ROOT_DIR/.build/release/Veil"
SPARKLE_FW="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"

if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: Release binary not found at $BIN_PATH" >&2
    exit 1
fi

if [[ ! -d "$SPARKLE_FW" ]]; then
    echo "Error: Sparkle.framework not found at $SPARKLE_FW" >&2
    exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Frameworks"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/Veil"
chmod +x "$APP_BUNDLE/Contents/MacOS/Veil"

# Embed Sparkle.framework preserving symlinks
cp -R "$SPARKLE_FW" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"

# Ensure executable finds embedded Sparkle.framework via @rpath
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP_BUNDLE/Contents/MacOS/Veil" 2>/dev/null || true

# Generate minimalist monochrome AppIcon.icns
ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"
swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in sizes {
    let size = NSSize(width: px, height: px)
    let image = NSImage(size: size)
    image.lockFocus()

    let rect = NSRect(origin: .zero, size: size)
    let inset = CGFloat(px) * 0.08
    let bgRect = rect.insetBy(dx: inset, dy: inset)
    let radius = CGFloat(px) * 0.22
    let path = NSBezierPath(roundedRect: bgRect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.14, green: 0.15, blue: 0.18, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.10, alpha: 1.0)
    )
    gradient?.draw(in: path, angle: -90)

    // Subtle outer hairline
    NSColor(calibratedWhite: 1.0, alpha: 0.12).setStroke()
    path.lineWidth = max(1.0, CGFloat(px) * 0.012)
    path.stroke()

    // Minimalist concentric veil ring
    let outerR = CGFloat(px) * 0.26
    let center = NSPoint(x: CGFloat(px) / 2, y: CGFloat(px) / 2)
    let ring = NSBezierPath(
        ovalIn: NSRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2)
    )
    NSColor(calibratedWhite: 0.94, alpha: 0.92).setStroke()
    ring.lineWidth = max(1.5, CGFloat(px) * 0.055)
    ring.stroke()

    let innerR = CGFloat(px) * 0.09
    let dot = NSBezierPath(
        ovalIn: NSRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2)
    )
    NSColor(calibratedWhite: 0.94, alpha: 0.92).setFill()
    dot.fill()

    image.unlockFocus()

    if let tiff = image.tiffRepresentation,
       let rep = NSBitmapImageRep(data: tiff),
       let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    }
}
SWIFT
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET_DIR")"

# Render Info.plist
sed \
    -e "s|__VERSION__|$VERSION|g" \
    -e "s|__BUILD_NUMBER__|$BUILD_NUMBER|g" \
    -e "s|__FEED_URL__|$FEED_URL|g" \
    -e "s|__PUBLIC_ED_KEY__|$PUBLIC_ED_KEY|g" \
    "$ROOT_DIR/Resources/Info.plist.template" > "$APP_BUNDLE/Contents/Info.plist"

# Codesign nested Sparkle components then app bundle
SIGN_ARGS=(--force --sign "$CODESIGN_IDENTITY")
if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
    SIGN_ARGS+=(--options runtime --timestamp)
fi

SPARKLE_V="$APP_BUNDLE/Contents/Frameworks/Sparkle.framework/Versions/B"
for item in \
    "$SPARKLE_V/XPCServices/Installer.xpc" \
    "$SPARKLE_V/XPCServices/Downloader.xpc" \
    "$SPARKLE_V/Updater.app" \
    "$SPARKLE_V/Autoupdate" \
    "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
do
    if [[ -e "$item" ]]; then
        codesign "${SIGN_ARGS[@]}" "$item"
    fi
done

codesign "${SIGN_ARGS[@]}" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Built $APP_BUNDLE ($(du -sh "$APP_BUNDLE" | awk '{print $1}'))"
