import CoreImage
import UIKit
import Vision

/// Local dark-icon generation: cut the subject out of the light icon and
/// composite it on a deep-gray gradient (#282828 → #101010), Apple-style.
///
/// Subject extraction unions two on-device masks so fine detail survives:
/// 1. Vision's foreground-instance mask (Photos' lift-subject model) —
///    good at finding the main subject, but it can drop small disconnected
///    details (e.g. the middle dot in "E·Sign") and thin strokes.
/// 2. A detail mask from colour contrast against the icon's background
///    colour (corner average): pixels far from the background colour, or
///    bright low-saturation strokes on a saturated/darker background,
///    are kept even when Vision missed them. The detail mask is gated by
///    a dilated Vision mask (plus bright strokes anywhere) so gradient
///    backgrounds are not kept wholesale, and small components down to a
///    few pixels are preserved instead of being cleaned away.
/// When Vision finds nothing, a corner-color flood fill is the fallback.
/// The logo's shape and colors are never altered — only the background
/// changes. No network, no AI API: everything runs on the iPhone.
enum DarkIconComposer {
    static func compose(from light: UIImage) -> UIImage? {
        guard let subject = detailedSubject(from: light) ?? floodSubject(from: light) else {
            return nil
        }
        let size = CGSize(width: 1024, height: 1024)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let colors = [
                UIColor(red: 0x28 / 255, green: 0x28 / 255, blue: 0x28 / 255, alpha: 1).cgColor,
                UIColor(red: 0x10 / 255, green: 0x10 / 255, blue: 0x10 / 255, alpha: 1).cgColor,
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient,
                                      start: CGPoint(x: 512, y: 0),
                                      end: CGPoint(x: 512, y: 1024),
                                      options: [])
            }
            // The subject image is full-frame (same layout as the
            // original icon), so draw it at original position/size —
            // 100% original size/position: only the background changes.
            subject.draw(in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
        }
    }

    // MARK: Vision + detail-mask union

    private static let side = 1024

    private static func detailedSubject(from image: UIImage) -> UIImage? {
        guard let cg = image.cgImage,
              var pixels = rgbaPixels(of: cg, side: side) else { return nil }

        // Background colour = average of the four corners.
        func offset(_ x: Int, _ y: Int) -> Int { (y * side + x) * 4 }
        var bg = [0, 0, 0]
        for (x, y) in [(4, 4), (side - 5, 4), (4, side - 5), (side - 5, side - 5)] {
            let o = offset(x, y)
            bg[0] += Int(pixels[o]); bg[1] += Int(pixels[o + 1]); bg[2] += Int(pixels[o + 2])
        }
        bg = bg.map { $0 / 4 }
        let bgMax = bg.max() ?? 0
        let bgMin = bg.min() ?? 0
        let bgIsBrightNeutral = bgMax >= 170 && bgMax - bgMin <= 70

        // Vision alpha (0 when Vision unavailable/finds nothing).
        var visionAlpha = [Float](repeating: 0, count: side * side)
        if let masked = visionSubject(from: image), let mcg = masked.cgImage,
           let mp = rgbaPixels(of: mcg, side: side) {
            for i in 0..<(side * side) { visionAlpha[i] = Float(mp[i * 4 + 3]) / 255 }
        }
        let hasVision = visionAlpha.contains { $0 > 0.5 }
        // Dilated Vision mask gates the detail mask: detail near the
        // subject (dots, serifs, thin strokes) is kept, distant
        // background texture is not.
        let gate = hasVision ? dilate(visionAlpha, radius: 14) : [Float](repeating: 1, count: side * side)

        var alpha = [Float](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                let i = y * side + x
                let o = i * 4
                let r = Int(pixels[o]), g = Int(pixels[o + 1]), b = Int(pixels[o + 2])
                let dr = r - bg[0], dg = g - bg[1], db = b - bg[2]
                let dist = sqrt(Float(dr * dr + dg * dg + db * db))
                // Soft contrast ramp: low threshold keeps anti-aliased
                // thin strokes instead of eroding them.
                var detail = smoothstep(30, 85, dist)
                // Bright, low-saturation strokes (white script/text) on a
                // saturated or darker background are detail anywhere,
                // even far from the Vision subject.
                let mx = max(r, g, b), mn = min(r, g, b)
                let brightStroke = !bgIsBrightNeutral && mx >= 165 && mx - mn <= 75
                if brightStroke {
                    detail = max(detail, smoothstep(140, 210, Float(mx)))
                }
                let gated = brightStroke ? detail : detail * gate[i]
                alpha[i] = max(visionAlpha[i], gated)
            }
        }

        // Keep small disconnected components (dots, diacritics) down to a
        // tiny area; only remove isolated specks below it, and only where
        // neither mask is confident.
        removeSpecks(&alpha, minArea: 6)

        for i in 0..<(side * side) {
            let o = i * 4
            let a = alpha[i]
            pixels[o] = UInt8(Float(pixels[o]) * a)
            pixels[o + 1] = UInt8(Float(pixels[o + 1]) * a)
            pixels[o + 2] = UInt8(Float(pixels[o + 2]) * a)
            pixels[o + 3] = UInt8(a * 255)
        }
        return Self.image(fromPremultiplied: pixels, side: side)
    }

    private static func smoothstep(_ lo: Float, _ hi: Float, _ v: Float) -> Float {
        let t = min(1, max(0, (v - lo) / (hi - lo)))
        return t * t * (3 - 2 * t)
    }

    /// Box dilation via two 1-D sliding-window max passes.
    private static func dilate(_ src: [Float], radius: Int) -> [Float] {
        var tmp = [Float](repeating: 0, count: side * side)
        var out = [Float](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                var m: Float = 0
                for dx in -radius...radius {
                    let xx = x + dx
                    if xx >= 0 && xx < side { m = max(m, src[y * side + xx]) }
                }
                tmp[y * side + x] = m
            }
        }
        for y in 0..<side {
            for x in 0..<side {
                var m: Float = 0
                for dy in -radius...radius {
                    let yy = y + dy
                    if yy >= 0 && yy < side { m = max(m, tmp[yy * side + x]) }
                }
                out[y * side + x] = m
            }
        }
        return out
    }

    /// Zero alpha in connected components (alpha > 0.35) smaller than
    /// minArea pixels. Deliberately tiny so dots survive.
    private static func removeSpecks(_ alpha: inout [Float], minArea: Int) {
        var seen = [Bool](repeating: false, count: side * side)
        for start in 0..<(side * side) where alpha[start] > 0.35 && !seen[start] {
            var stack = [start]
            var component: [Int] = []
            seen[start] = true
            while let i = stack.popLast() {
                component.append(i)
                let x = i % side, y = i / side
                for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]
                where nx >= 0 && ny >= 0 && nx < side && ny < side {
                    let n = ny * side + nx
                    if !seen[n] && alpha[n] > 0.35 {
                        seen[n] = true
                        stack.append(n)
                    }
                }
            }
            if component.count < minArea {
                for i in component { alpha[i] = 0 }
            }
        }
    }

    private static func rgbaPixels(of cg: CGImage, side: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side,
            bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        return pixels
    }

    private static func image(fromPremultiplied pixels: [UInt8], side: Int) -> UIImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let out = CGImage(width: side, height: side,
                                bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: side * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                provider: provider, decode: nil,
                                shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: out)
    }

    // MARK: Vision subject lift

    private static func visionSubject(from image: UIImage) -> UIImage? {
        guard #available(iOS 17.0, *), let cg = image.cgImage else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            return nil
        }
        do {
            let buffer = try result.generateMaskedImage(
                ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
            let ci = CIImage(cvPixelBuffer: buffer)
            let context = CIContext(options: nil)
            guard let out = context.createCGImage(ci, from: ci.extent) else { return nil }
            return UIImage(cgImage: out)
        } catch {
            return nil
        }
    }

    // MARK: Corner-color flood fill fallback

    private static func floodSubject(from image: UIImage) -> UIImage? {
        let floodSide = 512
        guard let cg = image.cgImage,
              var pixels = rgbaPixels(of: cg, side: floodSide) else { return nil }

        func offset(_ x: Int, _ y: Int) -> Int { (y * floodSide + x) * 4 }
        // Background = average of the four corners.
        var bg = [0, 0, 0]
        for (x, y) in [(2, 2), (floodSide - 3, 2), (2, floodSide - 3), (floodSide - 3, floodSide - 3)] {
            let o = offset(x, y)
            bg[0] += Int(pixels[o]); bg[1] += Int(pixels[o + 1]); bg[2] += Int(pixels[o + 2])
        }
        bg = bg.map { $0 / 4 }
        func isBackground(_ x: Int, _ y: Int) -> Bool {
            let o = offset(x, y)
            let dr = Int(pixels[o]) - bg[0]
            let dg = Int(pixels[o + 1]) - bg[1]
            let db = Int(pixels[o + 2]) - bg[2]
            return dr * dr + dg * dg + db * db < 48 * 48
        }

        var visited = [Bool](repeating: false, count: floodSide * floodSide)
        var queue: [(Int, Int)] = []
        for x in 0..<floodSide { queue.append((x, 0)); queue.append((x, floodSide - 1)) }
        for y in 0..<floodSide { queue.append((0, y)); queue.append((floodSide - 1, y)) }
        var head = 0
        while head < queue.count {
            let (x, y) = queue[head]; head += 1
            guard x >= 0, y >= 0, x < floodSide, y < floodSide, !visited[y * floodSide + x] else { continue }
            visited[y * floodSide + x] = true
            guard isBackground(x, y) else { continue }
            pixels[offset(x, y) + 3] = 0
            queue.append((x + 1, y)); queue.append((x - 1, y))
            queue.append((x, y + 1)); queue.append((x, y - 1))
        }

        return Self.image(fromPremultiplied: pixels, side: floodSide)
    }
}
