import AppKit

extension NSImage {
    /// A bright, saturated color from the artwork, for tinting the visualizer and scrubber.
    func vibrantColor() -> NSColor? {
        guard let image = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        var best: (score: CGFloat, hue: CGFloat, saturation: CGFloat, brightness: CGFloat)?
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let color = NSColor(srgbRed: CGFloat(pixels[i]) / 255, green: CGFloat(pixels[i + 1]) / 255,
                                blue: CGFloat(pixels[i + 2]) / 255, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            guard b > 0.2 else { continue }
            let score = s * 0.75 + b * 0.25
            if score > (best?.score ?? -1) { best = (score, h, s, b) }
        }
        guard let best, best.saturation > 0.15 else { return NSColor(white: 0.92, alpha: 1) }
        return NSColor(hue: best.hue, saturation: min(1, best.saturation * 1.1 + 0.05),
                       brightness: max(0.78, best.brightness), alpha: 1)
    }

    /// The Now Playing waveform's colours, one per bar, as an iPhone 15 Pro's island draws them:
    /// each bar takes the average colour of the matching vertical slice of the art (left to right),
    /// softened with its neighbours (1:2:1) and lifted in brightness, keeping hue and saturation.
    /// Fitted to Apple's bars to within about 3 levels (8-bit); muted, unlike `vibrantColor()`.
    func waveformColors(count: Int = 6) -> [NSColor]? {
        guard count > 0, let image = cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        // ArtworkView fills a square, so only the centred square is on screen (wide podcast or
        // video art loses its sides).
        let side = min(image.width, image.height)
        guard side > 0, let square = image.cropping(to: CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2,
                                                              width: side, height: side)) else { return nil }
        let cell = 12
        let width = count * cell
        var pixels = [UInt8](repeating: 0, count: width * cell * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: cell,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(square, in: CGRect(x: 0, y: 0, width: width, height: cell))
            return true
        }
        guard drawn else { return nil }

        // Each slice's average, un-premultiplied (a transparent slice reads as white).
        let slices: [SIMD3<Double>] = (0..<count).map { slice in
            var sum = SIMD3<Double>(0, 0, 0)
            var alpha = 0.0
            for y in 0..<cell {
                for x in slice * cell..<(slice + 1) * cell {
                    let p = (y * width + x) * 4
                    sum += SIMD3(Double(pixels[p]), Double(pixels[p + 1]), Double(pixels[p + 2]))
                    alpha += Double(pixels[p + 3])
                }
            }
            return alpha > 0 ? sum / alpha : SIMD3(1, 1, 1)
        }
        return (0..<count).map { i in
            let soft = (slices[max(0, i - 1)] + 2 * slices[i] + slices[min(count - 1, i + 1)]) / 4
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            NSColor(srgbRed: soft.x, green: soft.y, blue: soft.z, alpha: 1)
                .getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            return NSColor(colorSpace: .sRGB, hue: h, saturation: s, brightness: min(1, 0.24 + 0.69 * b), alpha: 1)
        }
    }
}
