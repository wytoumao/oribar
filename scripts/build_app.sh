#!/usr/bin/env bash
# NOTE: build_app.sh ONLY builds & signs ./build/Oribar.app.
# To verify and deliver to /Applications/Oribar.app, ALWAYS run ./scripts/verify_all.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIGURATION="${1:-release}"

if [[ "$CONFIGURATION" != "debug" && "$CONFIGURATION" != "release" ]]; then
    echo "Usage: $0 [debug|release]" >&2
    exit 1
fi

echo "==> Building OribarApp ($CONFIGURATION) -> Oribar.app..."
cd "$REPO_DIR"
swift build -c "$CONFIGURATION" --product OribarApp

BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"
BUILT_BINARY="$BIN_DIR/OribarApp"
if [[ ! -x "$BUILT_BINARY" ]]; then
    echo "Error: Built binary not found at $BUILT_BINARY" >&2
    exit 1
fi

BUILD_ROOT="$REPO_DIR/build"
APP_BUNDLE="$BUILD_ROOT/Oribar.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$BUILD_ROOT/AppIcon.iconset"
MASTER_ICON_OUT="$BUILD_ROOT/oribar_appicon_1024.png"

rm -rf "$APP_BUNDLE" "$ICONSET_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$ICONSET_DIR" "$(dirname "$MASTER_ICON_OUT")"

cp "$BUILT_BINARY" "$MACOS_DIR/Oribar"
chmod +x "$MACOS_DIR/Oribar"
# Strip debug symbols so local developer filesystem paths never ship inside the bundled binary.
strip -S "$MACOS_DIR/Oribar"
printf "APPL????" > "$CONTENTS_DIR/PkgInfo"

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Oribar</string>
    <key>CFBundleExecutable</key>
    <string>Oribar</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.oribar.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Oribar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.2</string>
    <key>CFBundleVersion</key>
    <string>102</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>CFBundleURLName</key>
            <string>io.oribar.app</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>oribar</string>
            </array>
        </dict>
    </array>
    <key>NSAppleEventsUsageDescription</key>
    <string>Oribar uses Apple Events to automate system commands, browser tabs, and deep app integrations.</string>
    <key>NSCameraUsageDescription</key>
    <string>Oribar accesses the camera when recording screen sessions with webcam overlay.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Oribar accesses the microphone when recording narrated screen captures.</string>
    <key>NSContactsUsageDescription</key>
    <string>Oribar searches Contacts so you can find and message contacts directly.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Oribar uses speech recognition for voice input and translation.</string>
    <key>NSSystemAdministrationUsageDescription</key>
    <string>Oribar needs file system access to index local documents and external drives.</string>
</dict>
</plist>
PLIST

echo "==> Generating Oribar AppIcon.icns via SwiftUI ImageRenderer + iconutil..."
swift - "$ICONSET_DIR" "$MASTER_ICON_OUT" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

struct OribarTransparentMasterIcon: View {
    var body: some View {
        ZStack {
            Color.clear

            ZStack {
                RoundedRectangle(cornerRadius: 184, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(hex: 0x34D399),
                                Color(hex: 0x06B6D4),
                                Color(hex: 0x0284C7),
                                Color(hex: 0x1E3A8A)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                RoundedRectangle(cornerRadius: 184, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [.white.opacity(0.32), .white.opacity(0.0)],
                            center: UnitPoint(x: 0.30, y: 0.14),
                            startRadius: 20,
                            endRadius: 560
                        )
                    )

                Canvas { ctx, size in
                    let w = size.width
                    let h = size.height

                    // Luminous diagonal speed trail
                    var trail = Path()
                    trail.move(to: CGPoint(x: w * 0.16, y: h * 0.76))
                    trail.addQuadCurve(
                        to: CGPoint(x: w * 0.56, y: h * 0.57),
                        control: CGPoint(x: w * 0.34, y: h * 0.74)
                    )
                    ctx.stroke(
                        trail,
                        with: .linearGradient(
                            Gradient(colors: [.white.opacity(0.0), Color(hex: 0x99F6E4, alpha: 0.78)]),
                            startPoint: CGPoint(x: w * 0.16, y: h * 0.76),
                            endPoint: CGPoint(x: w * 0.56, y: h * 0.57)
                        ),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round)
                    )

                    let tailTip = CGPoint(x: w * 0.19, y: h * 0.63)
                    let chest = CGPoint(x: w * 0.44, y: h * 0.62)
                    let belly = CGPoint(x: w * 0.64, y: h * 0.55)
                    let beakTip = CGPoint(x: w * 0.84, y: h * 0.40)
                    let crown = CGPoint(x: w * 0.71, y: h * 0.35)
                    let neckFold = CGPoint(x: w * 0.58, y: h * 0.43)
                    let topWingTip = CGPoint(x: w * 0.38, y: h * 0.17)
                    let backWingTip = CGPoint(x: w * 0.24, y: h * 0.31)
                    let spineMid = CGPoint(x: w * 0.47, y: h * 0.47)

                    ctx.drawLayer { shadowLayer in
                        shadowLayer.addFilter(.shadow(color: Color(hex: 0x091C54, alpha: 0.38), radius: 24, x: 0, y: 16))

                        var farWing = Path()
                        farWing.move(to: neckFold)
                        farWing.addLine(to: backWingTip)
                        farWing.addLine(to: spineMid)
                        farWing.closeSubpath()
                        shadowLayer.fill(
                            farWing,
                            with: .linearGradient(
                                Gradient(colors: [Color(hex: 0xBAE6FD), Color(hex: 0x7DD3FC)]),
                                startPoint: backWingTip,
                                endPoint: spineMid
                            )
                        )

                        var bellyFacet = Path()
                        bellyFacet.move(to: tailTip)
                        bellyFacet.addLine(to: chest)
                        bellyFacet.addLine(to: spineMid)
                        bellyFacet.closeSubpath()
                        shadowLayer.fill(
                            bellyFacet,
                            with: .linearGradient(
                                Gradient(colors: [Color(hex: 0xE2E8F0), Color(hex: 0xCBD5E1)]),
                                startPoint: spineMid,
                                endPoint: tailTip
                            )
                        )

                        var midBody = Path()
                        midBody.move(to: chest)
                        midBody.addLine(to: belly)
                        midBody.addLine(to: neckFold)
                        midBody.addLine(to: spineMid)
                        midBody.closeSubpath()
                        shadowLayer.fill(
                            midBody,
                            with: .linearGradient(
                                Gradient(colors: [.white, Color(hex: 0xE0F2FE)]),
                                startPoint: neckFold,
                                endPoint: chest
                            )
                        )

                        var heroWing = Path()
                        heroWing.move(to: topWingTip)
                        heroWing.addLine(to: neckFold)
                        heroWing.addLine(to: spineMid)
                        heroWing.closeSubpath()
                        shadowLayer.fill(
                            heroWing,
                            with: .linearGradient(
                                Gradient(colors: [.white, Color(hex: 0xF0F9FF)]),
                                startPoint: topWingTip,
                                endPoint: spineMid
                            )
                        )

                        var headUpper = Path()
                        headUpper.move(to: neckFold)
                        headUpper.addLine(to: crown)
                        headUpper.addLine(to: beakTip)
                        headUpper.closeSubpath()
                        shadowLayer.fill(headUpper, with: .color(.white))

                        var headLower = Path()
                        headLower.move(to: neckFold)
                        headLower.addLine(to: beakTip)
                        headLower.addLine(to: belly)
                        headLower.closeSubpath()
                        shadowLayer.fill(headLower, with: .color(Color(hex: 0xE0F2FE)))
                    }

                    var crease = Path()
                    crease.move(to: topWingTip); crease.addLine(to: spineMid)
                    crease.move(to: spineMid); crease.addLine(to: neckFold)
                    crease.move(to: neckFold); crease.addLine(to: beakTip)
                    ctx.stroke(crease, with: .color(Color(hex: 0x0284C7, alpha: 0.22)), lineWidth: 2.5)
                }
                .frame(width: 824, height: 824)
                .clipShape(RoundedRectangle(cornerRadius: 184, style: .continuous))

                RoundedRectangle(cornerRadius: 184, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.62), .white.opacity(0.12), .white.opacity(0.28)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 5
                    )
            }
            .frame(width: 824, height: 824)
            .shadow(color: .black.opacity(0.20), radius: 24, x: 0, y: 14)
        }
        .frame(width: 1024, height: 1024)
    }
}

func downsample(_ master: CGImage, to pixelSize: Int) -> CGImage? {
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: bitmapInfo
    ) else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(master, in: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    return ctx.makeImage()
}

func writePNG(_ image: CGImage, to url: URL) -> Bool {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let masterOutURL = URL(fileURLWithPath: CommandLine.arguments[2])

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let masterImage: CGImage = MainActor.assumeIsolated {
    let renderer = ImageRenderer(content: OribarTransparentMasterIcon())
    renderer.scale = 1.0
    renderer.colorMode = .nonLinear
    renderer.proposedSize = ProposedViewSize(width: 1024, height: 1024)
    guard let cg = renderer.cgImage else {
        fputs("Failed to render Oribar master icon\n", stderr)
        exit(1)
    }
    return cg
}

if !writePNG(masterImage, to: masterOutURL) {
    exit(1)
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, size) in specs {
    guard let img = downsample(masterImage, to: size) else { exit(1) }
    if !writePNG(img, to: iconsetURL.appendingPathComponent(filename)) {
        exit(1)
    }
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

SIGN_IDENTITY="${ORIBAR_SIGN_IDENTITY:-Oribar Local Dev}"
if [[ "$SIGN_IDENTITY" != "-" ]] && security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$SIGN_IDENTITY\""; then
    echo "==> Codesigning $APP_BUNDLE with identity \"$SIGN_IDENTITY\"..."
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
    echo "==> Warning: Code signing identity \"$SIGN_IDENTITY\" not found; falling back to ad-hoc signing (TCC permissions will reset on rebuild)."
    codesign --force --deep --sign - "$APP_BUNDLE"
fi
codesign --verify --deep --strict "$APP_BUNDLE"
codesign -d -r - "$APP_BUNDLE" 2>&1 || true
echo "==> Built: $APP_BUNDLE"
