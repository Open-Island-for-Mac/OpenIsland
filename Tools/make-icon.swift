// Draws Open Island's app icon into an .iconset folder: swift Tools/make-icon.swift <out.iconset>
//
// The mark is the island itself: black, flush with a dark bezel along the top, curving out into it
// with concave fillets and rounded below, on silver glass like macOS 27's Siri AI icon. A thin
// prismatic caustic (cool blue to white to warm amber, Siri AI's colours) runs under it, and it
// carries what it shows most: round album art and music bars.
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

/// Apple's continuous-corner squircle (a superellipse), the shape of every macOS icon.
func squircle(_ rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let n = 5.0, steps = 360
    for i in 0...steps {
        let t = Double(i) / Double(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = pow(abs(c), 2 / n) * (c < 0 ? -1 : 1)
        let y = pow(abs(s), 2 / n) * (s < 0 ? -1 : 1)
        let point = CGPoint(x: rect.midX + x * rect.width / 2, y: rect.midY + y * rect.height / 2)
        i == 0 ? path.move(to: point) : path.addLine(to: point)
    }
    path.closeSubpath()
    return path
}

/// The island: top edge flush at `top`, concave fillets of `ear` into the bezel, rounded bottom.
func island(centerX: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat, ear: CGFloat) -> CGPath {
    let left = centerX - width / 2, right = centerX + width / 2, bottom = top - height
    let r = height / 2
    let path = CGMutablePath()
    path.move(to: CGPoint(x: left - ear, y: top))
    path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left, y: top - ear), radius: ear)
    path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left + r, y: bottom), radius: r)
    path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: bottom + r), radius: r)
    path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right + ear, y: top), radius: ear)
    path.closeSubpath()
    return path
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func render(_ pixels: Int) -> Data {
    let s = CGFloat(pixels)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

    // macOS icon grid: an 824/1024 body, with room for its shadow.
    let inset = s * 100 / 1024
    let body = CGRect(x: inset, y: inset * 1.15, width: s - 2 * inset, height: s - 2 * inset)
    let shape = squircle(body)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: color(0, 0, 0, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(color(0.9, 0.91, 0.93))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    // Silver glass: bright at the top, a little cooler below.
    let glass = CGGradient(colorsSpace: space, colors: [color(0.985, 0.985, 0.99), color(0.86, 0.875, 0.9)] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(glass, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

    // The bezel along the top edge, and the island hanging from it.
    let bezelHeight = body.height * 0.2
    let bezelTop = body.maxY
    let bezel = CGRect(x: body.minX, y: bezelTop - bezelHeight, width: body.width, height: bezelHeight)
    let graphite = CGGradient(colorsSpace: space, colors: [color(0.15, 0.155, 0.17), color(0, 0, 0)] as CFArray,
                              locations: [0, 1])!
    ctx.saveGState()
    ctx.clip(to: bezel)
    ctx.drawLinearGradient(graphite, start: CGPoint(x: 0, y: bezel.maxY), end: CGPoint(x: 0, y: bezel.minY), options: [])
    ctx.restoreGState()

    let islandWidth = body.width * 0.66
    let islandHeight = body.height * 0.24
    let ear = islandHeight * 0.3
    let islandTop = bezel.minY + 0.5
    let islandPath = island(centerX: body.midX, top: islandTop, width: islandWidth, height: islandHeight, ear: ear)

    // Siri AI's caustic: a thin line of light under the island, blue on one side, amber on the other.
    ctx.saveGState()
    let caustic = island(centerX: body.midX, top: islandTop, width: islandWidth + s * 0.012, height: islandHeight + s * 0.012, ear: ear)
    ctx.addPath(caustic)
    ctx.clip()
    let prism = CGGradient(colorsSpace: space,
                           colors: [color(0.25, 0.5, 1.0), color(0.85, 0.92, 1.0), color(1.0, 0.98, 0.94),
                                    color(1.0, 0.82, 0.62), color(1.0, 0.45, 0.2)] as CFArray,
                           locations: [0, 0.3, 0.5, 0.7, 1])!
    ctx.drawLinearGradient(prism, start: CGPoint(x: body.midX - islandWidth / 2, y: 0),
                           end: CGPoint(x: body.midX + islandWidth / 2, y: 0), options: [])
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.035, color: color(0.15, 0.25, 0.6, 0.25))
    ctx.addPath(islandPath)
    ctx.setFillColor(color(0, 0, 0))
    ctx.fillPath()
    ctx.restoreGState()

    // What it carries: round album art on the left, music bars on the right, each centred in the
    // island's rounded end so the padding is even, as in the app.
    let glyph = islandHeight * 0.56
    let capInset = (islandHeight - glyph) / 2
    let islandBottom = islandTop - islandHeight
    let art = CGRect(x: body.midX - islandWidth / 2 + capInset, y: islandBottom + capInset, width: glyph, height: glyph)
    let artGradient = CGGradient(colorsSpace: space, colors: [color(0.98, 0.98, 1.0), color(0.72, 0.76, 0.84)] as CFArray,
                                 locations: [0, 1])!
    ctx.saveGState()
    ctx.addEllipse(in: art)
    ctx.clip()
    ctx.drawLinearGradient(artGradient, start: CGPoint(x: art.minX, y: art.maxY), end: CGPoint(x: art.maxX, y: art.minY), options: [])
    ctx.restoreGState()

    let barWidth = glyph * 0.16
    let gap = barWidth * 0.75
    let heights: [CGFloat] = [0.45, 0.8, 0.6, 0.95]
    let barsWidth = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    var x = body.midX + islandWidth / 2 - capInset - (glyph + barsWidth) / 2
    let midY = islandBottom + islandHeight / 2
    ctx.setFillColor(color(1, 1, 1))
    for h in heights {
        let height = glyph * h
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: midY - height / 2, width: barWidth, height: height),
                           cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
        ctx.fillPath()
        x += barWidth + gap
    }

    // A soft highlight along the glass's top edge.
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.setStrokeColor(color(1, 1, 1, 0.5))
    ctx.setLineWidth(max(1, s * 0.004))
    ctx.strokePath()
    ctx.restoreGState()

    let image = ctx.makeImage()!
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, pixels) in sizes {
    try render(pixels).write(to: output.appendingPathComponent("\(name).png"))
}
