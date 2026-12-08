// Draw each macOS icon representation at its native resolution.
// Usage: swift Artwork/DrawIcon.swift /tmp/Silica.iconset
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
func gradient(_ colors: [CGColor], _ stops: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: stops)!
}

func squircle() -> CGPath {
    let p = CGMutablePath()
    p.move(to: point(512, 92))
    p.addLine(to: point(625, 92))
    p.addCurve(to: point(932, 399), control1: point(865, 92), control2: point(932, 159))
    p.addLine(to: point(932, 625))
    p.addCurve(to: point(625, 932), control1: point(932, 865), control2: point(865, 932))
    p.addLine(to: point(399, 932))
    p.addCurve(to: point(92, 625), control1: point(159, 932), control2: point(92, 865))
    p.addLine(to: point(92, 399))
    p.addCurve(to: point(399, 92), control1: point(92, 159), control2: point(159, 92))
    p.closeSubpath()
    return p
}

func signal() -> CGPath {
    let p = CGMutablePath()
    p.move(to: point(224, 534))
    p.addLine(to: point(340, 534))
    p.addQuadCurve(to: point(355, 523), control: point(350, 534))
    p.addLine(to: point(443, 320))
    p.addQuadCurve(to: point(458, 321), control: point(450, 304))
    p.addLine(to: point(559, 686))
    p.addQuadCurve(to: point(575, 688), control: point(566, 707))
    p.addLine(to: point(642, 508))
    p.addQuadCurve(to: point(665, 493), control: point(648, 493))
    p.addLine(to: point(800, 493))
    return p
}

func drawIcon(size: Int, url: URL) throws {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: 0, space: colorSpace,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: -scale)
    context.translateBy(x: 0, y: -1024)
    let tile = squircle()
    // Set the shadow in device space because Quartz shadows ignore the CTM.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -11 * scale), blur: 16 * scale,
                      color: color(0x061126, alpha: 0.42))
    context.addPath(tile)
    context.setFillColor(color(0x0e182a))
    context.fillPath()
    context.restoreGState()

    context.addPath(tile)
    context.clip()
    let background = gradient([color(0x172c48), color(0x182346), color(0x101529), color(0x0c202b)],
                              [0, 0.32, 0.72, 1])
    context.drawLinearGradient(background, start: point(180, 90), end: point(796, 953),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    func light(_ center: CGPoint, radius: CGFloat, hue: UInt32, alpha: CGFloat) {
        let glow = gradient([color(hue, alpha: alpha), color(hue, alpha: 0)], [0, 1])
        context.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center,
                                   endRadius: radius, options: [])
    }
    light(point(142, 205), radius: 599, hue: 0x4b9cac, alpha: 0.42)
    light(point(847, 164), radius: 540, hue: 0x7766d1, alpha: 0.43)
    light(point(705, 928), radius: 465, hue: 0x389496, alpha: 0.38)

    // Etched chart lines are visible on the large icon and dissolve at Dock sizes.
    context.saveGState()
    for coordinate in stride(from: 232, through: 792, by: 112) {
        context.move(to: point(CGFloat(coordinate), 171))
        context.addLine(to: point(CGFloat(coordinate), 852))
        context.move(to: point(172, CGFloat(coordinate)))
        context.addLine(to: point(852, CGFloat(coordinate)))
    }
    context.setLineWidth(1.7)
    context.setStrokeColor(color(0xbde5fb, alpha: 0.10))
    context.strokePath()
    context.restoreGState()

    let wave = signal()
    let weight: CGFloat = size <= 32 ? 76 : 64
    func strokeWave(offsetY: CGFloat, width: CGFloat, tone: CGColor) {
        context.saveGState()
        context.translateBy(x: 0, y: offsetY)
        context.addPath(wave)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(tone)
        context.strokePath()
        context.restoreGState()
    }
    strokeWave(offsetY: 15, width: weight + 8, tone: color(0x081524, alpha: 0.58))
    for (expansion, opacity) in [(32.0, 0.036), (20.0, 0.045), (10.0, 0.08)] {
        strokeWave(offsetY: 0, width: weight + expansion, tone: color(0x64ffdb, alpha: opacity))
    }
    strokeWave(offsetY: 0, width: weight, tone: color(0xdfedff))
    context.saveGState()
    context.addPath(wave.copy(strokingWithWidth: weight - 5, lineCap: .round,
                              lineJoin: .round, miterLimit: 2))
    context.clip()
    let signalLight = gradient([color(0x90bdff), color(0xccedff), color(0x74e4f2), color(0x7dffcd)],
                               [0, 0.35, 0.60, 1])
    context.drawLinearGradient(signalLight, start: point(200, 415), end: point(797, 618),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()

    context.saveGState()
    context.addPath(tile.copy(strokingWithWidth: 6.2, lineCap: .round,
                              lineJoin: .round, miterLimit: 2))
    context.clip()
    let rim = gradient([color(0xe3f6ff, alpha: 0.62), color(0xabdeee, alpha: 0.08),
                        color(0xa6ffef, alpha: 0.33)], [0, 0.55, 1])
    context.drawLinearGradient(rim, start: point(343, 96), end: point(563, 932),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
    guard let image = context.makeImage(),
          let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(output, image, nil)
    guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for logicalSize in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let suffix = density == 2 ? "@2x" : ""
        let name = "icon_\(logicalSize)x\(logicalSize)\(suffix).png"
        try drawIcon(size: logicalSize * density, url: dir.appendingPathComponent(name))
    }
}
