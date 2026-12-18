#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="TrayHide"
BUNDLE_ID="com.trayhide.app"
VERSION="$(awk -F'"' '/^version =/{print $2; exit}' Cargo.toml)"
DIST_DIR="$ROOT/dist"
APP_DIR="$DIST_DIR/${APP_NAME}.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

echo "[1/4] Building Rust + native macOS release binary..."
cargo build --release

echo "[2/4] Assembling ${APP_NAME}.app bundle (v${VERSION})..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"
cp "$ROOT/target/release/trayhide" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "[3/4] Generating crisp native AppIcon.icns..."
ICONSET_DIR="$DIST_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]

func renderIcon(px: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)

    let pad = s * 0.08
    let bgRect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: s * 0.21, yRadius: s * 0.21)
    let grad = NSGradient(colors: [
        NSColor(srgbRed: 0.14, green: 0.12, blue: 0.24, alpha: 1.0),
        NSColor(srgbRed: 0.07, green: 0.07, blue: 0.14, alpha: 1.0),
    ])!
    grad.draw(in: bgPath, angle: -90)

    NSColor(white: 1.0, alpha: 0.15).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.014)
    bgPath.stroke()

    // Stylized top menu bar strip + chevron pill
    let barRect = CGRect(x: s * 0.18, y: s * 0.36, width: s * 0.64, height: s * 0.28)
    let barPath = NSBezierPath(roundedRect: barRect, xRadius: s * 0.08, yRadius: s * 0.08)
    let barGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.50, green: 0.38, blue: 0.96, alpha: 1.0),
        NSColor(srgbRed: 0.35, green: 0.26, blue: 0.84, alpha: 1.0),
    ])!
    barGrad.draw(in: barPath, angle: -90)

    // Left muted dots (hidden icons) + divider + crisp white chevron
    NSColor(white: 1.0, alpha: 0.35).setFill()
    let d = s * 0.065
    NSBezierPath(ovalIn: CGRect(x: s * 0.26, y: (s - d) * 0.5, width: d, height: d)).fill()
    NSBezierPath(ovalIn: CGRect(x: s * 0.37, y: (s - d) * 0.5, width: d, height: d)).fill()

    NSColor(white: 1.0, alpha: 0.55).setStroke()
    let sep = NSBezierPath()
    sep.lineWidth = max(1.0, s * 0.022)
    sep.lineCapStyle = .round
    sep.move(to: NSPoint(x: s * 0.52, y: s * 0.42))
    sep.line(to: NSPoint(x: s * 0.52, y: s * 0.58))
    sep.stroke()

    NSColor.white.setStroke()
    let chev = NSBezierPath()
    chev.lineWidth = max(1.5, s * 0.036)
    chev.lineCapStyle = .round
    chev.lineJoinStyle = .round
    chev.move(to: NSPoint(x: s * 0.70, y: s * 0.58))
    chev.line(to: NSPoint(x: s * 0.61, y: s * 0.50))
    chev.line(to: NSPoint(x: s * 0.70, y: s * 0.42))
    chev.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
] {
    try! renderIcon(px: px).write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "[4/4] Signing ${APP_NAME}.app..."
SIGN_ID="${CODESIGN_IDENTITY:--}"
codesign --force --deep --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

BIN_SIZE="$(ls -lh "$MACOS_DIR/$APP_NAME" | awk '{print $5}')"
echo ""
echo "Done: $APP_DIR (binary: $BIN_SIZE)"
echo "Linked frameworks audit:"
otool -L "$MACOS_DIR/$APP_NAME" | sed 's/^/  /'
