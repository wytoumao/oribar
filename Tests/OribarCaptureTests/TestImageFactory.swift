import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation
import OribarCore

enum TestImageFactory {
    private static let ciContext = CIContext()

    static func makeRGBAImage(width: Int, height: Int, draw: (CGContext, CGSize) -> Void) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: bitmapInfo
        )!
        draw(ctx, CGSize(width: width, height: height))
        return ctx.makeImage()!
    }

    static func makeQuadrantColorImage(width: Int = 200, height: Int = 200) -> CGImage {
        makeRGBAImage(width: width, height: height) { ctx, size in
            let hw = size.width / 2
            let hh = size.height / 2
            // CG bottom-left origin:
            // Top-left in top-left coords => y in [hh, height]
            ctx.setFillColor(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: hh, width: hw, height: hh))
            // Top-right => x in [hw, width], y in [hh, height]
            ctx.setFillColor(NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1).cgColor)
            ctx.fill(CGRect(x: hw, y: hh, width: hw, height: hh))
            // Bottom-left => x in [0, hw], y in [0, hh]
            ctx.setFillColor(NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: hw, height: hh))
            // Bottom-right => x in [hw, width], y in [0, hh]
            ctx.setFillColor(NSColor(srgbRed: 0.12, green: 0.24, blue: 0.48, alpha: 1).cgColor)
            ctx.fill(CGRect(x: hw, y: 0, width: hw, height: hh))
        }
    }

    static func makeTallScrollDocument(width: Int = 360, height: Int = 720) -> CGImage {
        makeRGBAImage(width: width, height: height) { ctx, size in
            ctx.setFillColor(NSColor(srgbRed: 0.97, green: 0.98, blue: 0.99, alpha: 1).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))

            // Draw distinct non-repeating bands from top (CG maxY) to bottom (CG 0)
            let bandCount = height / 40
            for i in 0..<bandCount {
                let topLeftY = CGFloat(i * 40)
                let cgY = size.height - topLeftY - 40
                let hue = CGFloat(i) / CGFloat(max(1, bandCount))
                let barColor = NSColor(calibratedHue: hue, saturation: 0.72, brightness: 0.85, alpha: 1.0)
                ctx.setFillColor(barColor.cgColor)
                let barWidth = 90.0 + CGFloat((i * 37) % 210)
                ctx.fill(CGRect(x: 24, y: cgY + 8, width: barWidth, height: 22))

                // Unique marker square on right side per band
                ctx.setFillColor(NSColor(srgbRed: 0.15, green: 0.18, blue: 0.24, alpha: 1).cgColor)
                let markerX = 280.0 + CGFloat((i * 19) % 45)
                ctx.fill(CGRect(x: markerX, y: cgY + 10, width: 16, height: 16))
            }
        }
    }

    static func makeHorizontalScrollDocument(width: Int = 640, height: Int = 240) -> CGImage {
        makeRGBAImage(width: width, height: height) { ctx, size in
            ctx.setFillColor(NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))

            let colCount = width / 40
            for i in 0..<colCount {
                let x = CGFloat(i * 40)
                let hue = CGFloat(i) / CGFloat(max(1, colCount))
                ctx.setFillColor(NSColor(calibratedHue: hue, saturation: 0.75, brightness: 0.82, alpha: 1).cgColor)
                let barHeight = 50.0 + CGFloat((i * 43) % 140)
                ctx.fill(CGRect(x: x + 8, y: 24, width: 22, height: barHeight))
            }
        }
    }

    static func makeTextImage(
        lines: [(text: String, topY: CGFloat)],
        width: Int = 640,
        height: Int = 320,
        backgroundColor: ColorRGBA = ColorRGBA(hex: "#F4F6FA"),
        textColor: ColorRGBA = ColorRGBA(hex: "#181A1F"),
        fontSize: CGFloat = 34
    ) -> CGImage {
        makeRGBAImage(width: width, height: height) { ctx, size in
            ctx.setFillColor(backgroundColor.nsColor.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))

            let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            for lineInfo in lines {
                let attrStr = NSAttributedString(
                    string: lineInfo.text,
                    attributes: [
                        .font: font,
                        .foregroundColor: textColor.nsColor
                    ]
                )
                let ctLine = CTLineCreateWithAttributedString(attrStr)
                let cgY = size.height - lineInfo.topY - fontSize
                ctx.saveGState()
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: 42, y: cgY)
                CTLineDraw(ctLine, ctx)
                ctx.restoreGState()
            }
        }
    }

    static func makeQRCodeImage(payload: String, size: Int = 260) -> CGImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"

        let rawOutput = filter.outputImage!
        let qrWidth = rawOutput.extent.width
        let scale = floor(CGFloat(size - 48) / max(1, qrWidth))
        let scaled = rawOutput.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let qrCG = ciContext.createCGImage(scaled, from: scaled.extent)!

        return makeRGBAImage(width: size, height: size) { ctx, canvas in
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(origin: .zero, size: canvas))
            let drawRect = CGRect(
                x: (canvas.width - CGFloat(qrCG.width)) / 2,
                y: (canvas.height - CGFloat(qrCG.height)) / 2,
                width: CGFloat(qrCG.width),
                height: CGFloat(qrCG.height)
            )
            ctx.interpolationQuality = .none
            ctx.draw(qrCG, in: drawRect)
        }
    }

    static func makeForegroundSubjectImage(size: Int = 400) -> CGImage {
        makeRGBAImage(width: size, height: size) { ctx, canvas in
            let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            let grad = CGGradient(
                colorsSpace: cs,
                colors: [NSColor.systemBlue.cgColor, NSColor.white.cgColor] as CFArray,
                locations: [0, 1]
            )!
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: canvas.height),
                end: CGPoint(x: 0, y: 0),
                options: []
            )
            let s = CGFloat(size)
            ctx.setFillColor(NSColor(srgbRed: 0.85, green: 0.35, blue: 0.15, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: s * 0.275, y: s * 0.20, width: s * 0.45, height: s * 0.45))
            ctx.setFillColor(NSColor(srgbRed: 0.95, green: 0.55, blue: 0.25, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: s * 0.3375, y: s * 0.2875, width: s * 0.275, height: s * 0.275))
            ctx.setFillColor(NSColor(srgbRed: 0.20, green: 0.65, blue: 0.25, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: s * 0.475, y: s * 0.625, width: s * 0.1125, height: s * 0.175))
        }
    }

    static func makeAnimationFrames(count: Int = 4, width: Int = 160, height: Int = 120) -> [CGImage] {
        let colors: [NSColor] = [.systemRed, .systemGreen, .systemBlue, .systemOrange, .systemPurple]
        return (0..<count).map { idx in
            makeRGBAImage(width: width, height: height) { ctx, size in
                ctx.setFillColor(colors[idx % colors.count].cgColor)
                ctx.fill(CGRect(origin: .zero, size: size))
                ctx.setFillColor(NSColor.white.cgColor)
                let boxX = CGFloat(16 + (idx * 24) % max(20, width - 48))
                ctx.fill(CGRect(x: boxX, y: size.height * 0.35, width: 28, height: 28))
            }
        }
    }
}
