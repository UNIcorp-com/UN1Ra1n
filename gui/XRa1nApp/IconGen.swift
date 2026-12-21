import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("usage: icon_gen <output.iconset>\n", stderr)
    exit(2)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

// Work in a top-left, 1024 pt coordinate system. Small Finder sizes use the
// same silhouette with a slightly larger mark and no fine specular edges.
private func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

private func housing(inset: CGFloat) -> CGPath {
    let a = inset, b = 1024 - inset
    let r = (b - a) * 0.304
    let c = r * 0.31
    let path = CGMutablePath()
    path.move(to: CGPoint(x: a + r, y: a))
    path.addLine(to: CGPoint(x: b - r, y: a))
    path.addCurve(to: CGPoint(x: b, y: a + r), control1: CGPoint(x: b - c, y: a),
                  control2: CGPoint(x: b, y: a + c))
    path.addLine(to: CGPoint(x: b, y: b - r))
    path.addCurve(to: CGPoint(x: b - r, y: b), control1: CGPoint(x: b, y: b - c),
                  control2: CGPoint(x: b - c, y: b))
    path.addLine(to: CGPoint(x: a + r, y: b))
    path.addCurve(to: CGPoint(x: a, y: b - r), control1: CGPoint(x: a + c, y: b),
                  control2: CGPoint(x: a, y: b - c))
    path.addLine(to: CGPoint(x: a, y: a + r))
    path.addCurve(to: CGPoint(x: a + r, y: a), control1: CGPoint(x: a, y: a + c),
                  control2: CGPoint(x: a + c, y: a))
    path.closeSubpath()
    return path
}

private func renderIcon(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let s = CGFloat(size)
    let small = size <= 32
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    context.clear(CGRect(x: 0, y: 0, width: s, height: s))
    context.translateBy(x: 0, y: s)
    context.scaleBy(x: s / 1024, y: -s / 1024)

    func paint(_ path: CGPath, _ colors: [UInt32], from: CGPoint, to: CGPoint) {
        let stops = colors.map { color($0) } as CFArray
        let gradient = CGGradient(colorsSpace: space, colors: stops, locations: nil)!
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(gradient, start: from, end: to,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    func glow(_ rgb: UInt32, alpha: CGFloat, center: CGPoint, radius: CGFloat) {
        let stops = [color(rgb, alpha: alpha), color(rgb, alpha: 0)] as CFArray
        let gradient = CGGradient(colorsSpace: space, colors: stops, locations: nil)!
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: radius, options: [])
    }

    let rim = housing(inset: 99)
    let face = housing(inset: small ? 110 : 106)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -s * 0.017), blur: s * 0.035,
                      color: color(0x000000, alpha: 0.46))
    context.addPath(rim)
    context.setFillColor(color(0x111618))
    context.fillPath()
    context.restoreGState()

    paint(rim, [0x9CA6A9, 0x4C575B, 0x2F393D, 0x111416, 0x454D50],
          from: CGPoint(x: 334, y: 95), to: CGPoint(x: 457, y: 931))
    paint(face, [0x323A3F, 0x192125, 0x0B1114, 0x101719],
          from: CGPoint(x: 347, y: 93), to: CGPoint(x: 662, y: 945))

    context.saveGState()
    context.addPath(face)
    context.clip()
    glow(0x96E4F8, alpha: 0.10, center: CGPoint(x: 118, y: 110), radius: 640)
    glow(0x3DFFCE, alpha: 0.14, center: CGPoint(x: 479, y: 559), radius: 425)
    if !small {
        context.addPath(housing(inset: 124))
        context.setStrokeColor(color(0xC2E8EB, alpha: 0.12))
        context.setLineWidth(2)
        context.strokePath()
    }
    context.restoreGState()

    // The negative spaces between the three facets keep the X readable in the Dock.
    let width: CGFloat = small ? 585 : 544
    func facet(_ points: [(CGFloat, CGFloat)]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map {
            CGPoint(x: 512 + ($0.0 - 0.5) * width, y: 512 + ($0.1 - 0.5) * width)
        })
        path.closeSubpath()
        return path
    }

    let upper = facet([(0.03,0.06), (0.32,0.06), (0.45,0.26), (0.305,0.46)])
    let lower = facet([(0.55,0.74), (0.695,0.54), (0.97,0.94), (0.68,0.94)])
    let slash = facet([(0.01,0.94), (0.68,0.06), (0.99,0.06), (0.32,0.94)])
    let mark = CGMutablePath()
    [upper, lower, slash].forEach { mark.addPath($0) }
    context.saveGState()
    context.setShadow(offset: .zero, blur: s * 0.051, color: color(0x36FFD2, alpha: 0.23))
    context.addPath(mark)
    context.setFillColor(color(0x53E7C3))
    context.fillPath()
    context.restoreGState()

    paint(upper, [0xE0FCFF, 0x90DFE8, 0x419CB0],
          from: CGPoint(x: 309, y: 272), to: CGPoint(x: 474, y: 479))
    paint(lower, [0x208883, 0x3BBFBA, 0x88EEEF],
          from: CGPoint(x: 565, y: 552), to: CGPoint(x: 741, y: 751))
    paint(slash, [0xC6FFF0, 0x70F4CD, 0x34DDB9, 0x1ABBAF],
          from: CGPoint(x: 689, y: 260), to: CGPoint(x: 340, y: 757))
    if !small {
        context.saveGState()
        context.addPath(mark)
        context.clip()
        context.addPath(mark)
        context.setStrokeColor(color(0xFFFFFF, alpha: 0.35))
        context.setLineWidth(5)
        context.strokePath()
        context.restoreGState()
    }
    return rep.representation(using: .png, properties: [:])!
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
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    try renderIcon(size: px).write(to: iconsetURL.appendingPathComponent(name))
}
