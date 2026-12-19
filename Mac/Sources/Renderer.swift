import CoreGraphics
import Foundation
import ImageIO

// Port of OnkeyRenderer from Windows/Source/Renderer.cs. Arm masks separate the arms from the ears
// and head in Onkey.png so each arm can swing about its shoulder. Rendering from
// the full-size sprite keeps Onkey sharp at every size and on Retina screens.
struct RenderedFrame {
    let image: CGImage
    let opaqueBounds: CGRect   // In canvas points, y-down.
}

// A shape lifted from the sprite as black ink with its original soft edge:
// the drawn pupils, and the inside of each eye outline (used to clip eyelids).
struct Cutout {
    let image: CGImage
    let center: CGPoint   // Ink-weighted centre, in sprite pixels (y-down).
    let rect: CGRect      // Bounds of the image, in sprite pixels (y-down).

    init?(ink: [(x: Int, y: Int, alpha: UInt8)]) {
        let minX = ink.map(\.x).min()!, maxX = ink.map(\.x).max()!
        let minY = ink.map(\.y).min()!, maxY = ink.map(\.y).max()!
        let w = maxX - minX + 1, h = maxY - minY + 1
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var sumX = 0.0, sumY = 0.0, weight = 0.0
        for p in ink {
            // Bitmap memory is top row first, matching the sprite's y-down rows.
            data[(p.y - minY) * ctx.bytesPerRow + (p.x - minX) * 4 + 3] = p.alpha
            sumX += Double(p.x) * Double(p.alpha); sumY += Double(p.y) * Double(p.alpha)
            weight += Double(p.alpha)
        }
        guard let image = ctx.makeImage(), weight > 0 else { return nil }
        self.image = image
        center = CGPoint(x: sumX / weight, y: sumY / weight)
        rect = CGRect(x: minX, y: minY, width: w, height: h)
    }
}

final class OnkeyRenderer {
    // Tall enough below him for his arms to hang straight down when he's carried.
    static let canvas = CGSize(width: 180, height: 148)
    private static let source = CGSize(width: 1774, height: 887)
    private static let petWidth: CGFloat = 140
    static let spriteScale = Double(petWidth / source.width)   // Canvas points per sprite pixel.
    // The moving pupils are the original drawn pupils shrunk slightly to leave
    // room to look around. Travel is in sprite pixels.
    static let pupilScale: CGFloat = 0.86
    static let pupilTravel: CGFloat = 13
    private let head, leftArm, rightArm: CGImage
    // The head with its drawn pupils painted white, and the pupils cut out of it.
    private let blankEyedHead: CGImage
    // His body without his arms (which the rig draws), with and without drawn pupils,
    // and his two hands from the drawing: [left, right], as ArmSpec.both.
    private let body, blankEyedBody: CGImage
    let hands: [CGImage]
    let pupils: [Cutout]
    // The area inside each eye's outline, and the skin colour just above the eyes.
    let eyeInteriors: [Cutout]
    let lidColor: CGColor
    // How his arms look: drawn in colours, or (for a skin from the builder) pictures bent along them.
    let armLook: ArmLook
    // Where his mouth opens (sprite pixels): the middle of its top, how much bigger than the
    // classic mouth, and its turn.
    let mouth: (x: CGFloat, y: CGFloat, scale: CGFloat, angle: CGFloat)

    // Fails if the skin's picture won't load or its eyes can't be found.
    init?(skin: Skin) {
        guard let sprite = Self.load(skin.url), let sides = skin.body ?? Self.bodySides(sprite) else { return nil }
        let left = CGMutablePath()
        left.addLines(between: [CGPoint(x: 0, y: 600), CGPoint(x: 330, y: 600),
                                CGPoint(x: 410, y: 722), CGPoint(x: 565, y: 722),
                                CGPoint(x: 620, y: 752), CGPoint(x: 643, y: 778),
                                CGPoint(x: 643, y: 887), CGPoint(x: 0, y: 887)])
        left.closeSubpath()
        let right = CGMutablePath()
        right.addLines(between: [CGPoint(x: 1137, y: 762), CGPoint(x: 1200, y: 748),
                                 CGPoint(x: 1340, y: 730), CGPoint(x: 1440, y: 620),
                                 CGPoint(x: 1774, y: 620), CGPoint(x: 1774, y: 887),
                                 CGPoint(x: 1137, y: 887)])
        right.closeSubpath()
        let everything = CGMutablePath()
        everything.addRect(CGRect(origin: .zero, size: Self.source))
        everything.addPath(left)
        everything.addPath(right)
        guard let l = Self.cut(sprite, left, evenOdd: false),
              let r = Self.cut(sprite, right, evenOdd: false),
              let h = Self.cut(sprite, everything, evenOdd: true) else { return nil }
        leftArm = l; rightArm = r; head = h
        // A builder skin says where its eyes are; the forehead above the left one gives the lids' colour.
        let seeds: [(Int, Int, Int)] = skin.extras?.eyes?.count == 2 ? skin.extras!.eyes!.map { (Int($0.x.rounded()), Int($0.y.rounded()), Int($0.radius.rounded())) }
            : [(753, 525, 75), (1056, 512, 75)]
        let lidSample = CGRect(x: seeds[0].0 - 5, y: seeds[0].1 - 120, width: 10, height: 10)
        guard let eyes = Self.erasePupils(h, seeds: seeds, lidSample: lidSample) else { return nil }
        blankEyedHead = eyes.head; pupils = eyes.pupils
        eyeInteriors = eyes.interiors
        lidColor = Hex.color(skin.extras?.lidColor) ?? eyes.lidColor
        armLook = ArmLook(skin.extras?.arms)
        let m = skin.extras?.mouth
        mouth = (CGFloat(m?.x ?? 900), CGFloat(m?.y ?? 696), CGFloat((m?.width ?? 120) / 120), CGFloat(m?.angle ?? 0))
        // The body is the drawing minus each arm from just outside his sides.
        let bodyPath = CGMutablePath()
        bodyPath.addRect(CGRect(origin: .zero, size: Self.source))
        bodyPath.addLines(between: ArmSpec.leftCut(sides.left)); bodyPath.closeSubpath()
        bodyPath.addLines(between: ArmSpec.rightCut(sides.right)); bodyPath.closeSubpath()
        guard let wholeBlank = Self.compose([blankEyedHead, l, r]),
              let b = Self.cut(sprite, bodyPath, evenOdd: true),
              let bb = Self.cut(wholeBlank, bodyPath, evenOdd: true) else { return nil }
        body = b; blankEyedBody = bb
        var hands: [CGImage] = []
        for spec in ArmSpec.both {
            // Only what's past the wrist; the rig draws the rest of the arm.
            let box = spec.handBox
            let keep = spec.out < 0 ? CGRect(x: box.minX, y: box.minY, width: spec.wrist.x - box.minX, height: box.height)
                : CGRect(x: spec.wrist.x, y: box.minY, width: box.maxX - spec.wrist.x, height: box.height)
            guard let hand = Self.cut(sprite, CGPath(rect: keep, transform: nil), evenOdd: false)?.cropping(to: box)
            else { return nil }
            hands.append(hand)
        }
        self.hands = hands
    }

    private static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // Whether both top corners are see-through, as they are unless a skin was saved with a background.
    static func hasClearCorners(_ url: URL) -> Bool {
        guard let sprite = load(url), let ctx = flippedContext(width: Int(source.width), height: Int(source.height)) else { return false }
        drawUpright(ctx, sprite, in: CGRect(origin: .zero, size: source))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return [10, Int(source.width) - 11].allSatisfy { data[10 * ctx.bytesPerRow + $0 * 4 + 3] < 100 }
    }

    // How wide an added skin's body is just above his arms, where it's clear of both them and his
    // ears. Kept between the classic body's sides and the green lines on the template.
    private static func bodySides(_ sprite: CGImage) -> (left: CGFloat, right: CGFloat)? {
        guard let ctx = flippedContext(width: Int(source.width), height: Int(source.height)) else { return nil }
        drawUpright(ctx, sprite, in: CGRect(origin: .zero, size: source))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var left = 880, right = 880
        for y in stride(from: 724, through: 740, by: 4) {
            let row = data + y * ctx.bytesPerRow
            var l = 880, r = 880
            while l > 470, row[l * 4 + 3] > 100 { l -= 1 }
            while r < 1330, row[r * 4 + 3] > 100 { r += 1 }
            left = min(left, l); right = max(right, r)
        }
        return (CGFloat(min(606, max(470, left - 6))), CGFloat(max(1150, min(1330, right + 6))))
    }

    private static func compose(_ layers: [CGImage]) -> CGImage? {
        guard let ctx = flippedContext(width: Int(source.width), height: Int(source.height)) else { return nil }
        for layer in layers { drawUpright(ctx, layer, in: CGRect(origin: .zero, size: source)) }
        return ctx.makeImage()
    }

    // A bitmap context whose coordinates run y-down, matching the GDI+ maths.
    private static func flippedContext(width: Int, height: Int) -> CGContext? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        return ctx
    }

    private static func drawUpright(_ ctx: CGContext, _ image: CGImage, in rect: CGRect) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    private static func cut(_ sprite: CGImage, _ path: CGPath, evenOdd: Bool) -> CGImage? {
        guard let ctx = flippedContext(width: Int(source.width), height: Int(source.height)) else { return nil }
        ctx.addPath(path)
        ctx.clip(using: evenOdd ? .evenOdd : .winding)
        drawUpright(ctx, sprite, in: CGRect(origin: .zero, size: source))
        return ctx.makeImage()
    }

    // Flood-fills each pupil (and its grey anti-aliased rim) with white, stopping at
    // the white ring inside the eye outline, and keeps what was removed as black ink
    // so the moving pupils keep their hand-drawn edges. Seeds are inside each pupil.
    private static func erasePupils(_ head: CGImage, seeds: [(Int, Int, Int)], lidSample: CGRect)
        -> (head: CGImage, pupils: [Cutout], interiors: [Cutout], lidColor: CGColor)? {
        let w = Int(source.width), h = Int(source.height)
        guard let ctx = flippedContext(width: w, height: h),
              let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        drawUpright(ctx, head, in: CGRect(origin: .zero, size: source))
        let stride = ctx.bytesPerRow
        var pupils: [Cutout] = []
        for (sx, sy, radius) in seeds {
            let seed = (sx, sy)
            var visited = Set<Int>(), stack = [seed]
            var ink: [(x: Int, y: Int, alpha: UInt8)] = []
            while let (x, y) = stack.popLast() {
                let dx = x - seed.0, dy = y - seed.1
                guard x >= 0, y >= 0, x < w, y < h, dx * dx + dy * dy < radius * radius,
                      visited.insert(y * w + x).inserted else { continue }
                let p = data + y * stride + x * 4
                let a = Int(p[3]), m = Int(max(p[0], p[1], p[2]))
                guard a > 100, m < 200 else { continue }
                // How dark the pixel is becomes how opaque the ink is.
                let lightness = min(255, m * 255 / a)
                ink.append((x, y, UInt8((255 - lightness) * a / 255)))
                p[0] = p[3]; p[1] = p[3]; p[2] = p[3]   // Premultiplied white.
                stack.append(contentsOf: [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)])
            }
            // One that reaches the edge of the search isn't ringed by white, so it's run into his face.
            let ringed = !ink.contains { ($0.x - seed.0) * ($0.x - seed.0) + ($0.y - seed.1) * ($0.y - seed.1) >= (radius - 2) * (radius - 2) }
            guard ink.count > 1000, ringed, let art = Cutout(ink: ink) else { return nil }
            pupils.append(art)
        }
        // With the pupils gone, each eye's inside is one light patch bounded by the dark
        // outline (and by the muzzle's outline where the muzzle overlaps the eye).
        var interiors: [Cutout] = []
        for (sx, sy, radius) in seeds {
            let seed = (sx, sy), reach = radius + 10
            var visited = Set<Int>(), stack = [seed]
            var ink: [(x: Int, y: Int, alpha: UInt8)] = []
            while let (x, y) = stack.popLast() {
                let dx = x - seed.0, dy = y - seed.1
                guard x >= 0, y >= 0, x < w, y < h, dx * dx + dy * dy < reach * reach,
                      visited.insert(y * w + x).inserted else { continue }
                let p = data + y * stride + x * 4
                let a = Int(p[3])
                guard a > 100 else { continue }
                let lightness = Int(max(p[0], p[1], p[2])) * 255 / a
                let greyness = Int(max(p[0], p[1], p[2])) - Int(min(p[0], p[1], p[2]))
                guard lightness >= 60, greyness * 255 / a < 60 else { continue }
                // Fully cover everything but the darkest edge pixels, so no pale ring shows.
                ink.append((x, y, UInt8(min(255, (lightness - 60) * 255 / 50))))
                stack.append(contentsOf: [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)])
            }
            guard ink.count > 1000, let interior = Cutout(ink: ink) else { return nil }
            interiors.append(interior)
        }
        // Average colour of a patch of forehead above the left eye.
        var rgb = [0, 0, 0], samples = 0
        let x0 = max(0, Int(lidSample.minX)), x1 = max(x0, min(w, Int(lidSample.maxX)))
        let y0 = max(0, Int(lidSample.minY)), y1 = max(y0, min(h, Int(lidSample.maxY)))
        for y in y0..<y1 { for x in x0..<x1 {
            let p = data + y * stride + x * 4
            guard p[3] > 250 else { continue }
            rgb[0] += Int(p[0]); rgb[1] += Int(p[1]); rgb[2] += Int(p[2]); samples += 1
        } }
        let lid = samples == 0 ? CGColor(srgbRed: 0.63, green: 0.33, blue: 0.2, alpha: 1)
            : CGColor(srgbRed: CGFloat(rgb[0]) / CGFloat(samples * 255), green: CGFloat(rgb[1]) / CGFloat(samples * 255),
                      blue: CGFloat(rgb[2]) / CGFloat(samples * 255), alpha: 1)
        guard let image = ctx.makeImage() else { return nil }
        return (image, pupils, interiors, lid)
    }

    // Where a point on the sprite lands on the canvas (points, y-down) for a given bounce.
    static func canvasPoint(_ p: CGPoint, bounce: CGFloat) -> CGPoint {
        let scale = petWidth / source.width
        return CGPoint(x: (canvas.width - petWidth) / 2 + p.x * scale, y: 26 - bounce + p.y * scale)
    }

    // Onkey as drawn, arms and all, for icons and for measuring how much room he takes.
    func render(pixelsPerPoint s: CGFloat, blankEyes: Bool = false) -> RenderedFrame? {
        draw(pixelsPerPoint: s, layers: [leftArm, rightArm, blankEyes ? blankEyedHead : head])
    }

    // Just his body: on screen the rig draws his arms around it.
    func renderBody(pixelsPerPoint s: CGFloat, blankEyes: Bool = false) -> RenderedFrame? {
        draw(pixelsPerPoint: s, layers: [blankEyes ? blankEyedBody : body])
    }

    private func draw(pixelsPerPoint s: CGFloat, layers: [CGImage]) -> RenderedFrame? {
        let w = Int((Self.canvas.width * s).rounded()), h = Int((Self.canvas.height * s).rounded())
        guard let ctx = Self.flippedContext(width: w, height: h) else { return nil }
        ctx.scaleBy(x: s, y: s)
        let scale = Self.petWidth / Self.source.width
        ctx.translateBy(x: (Self.canvas.width - Self.petWidth) / 2, y: 26)
        ctx.scaleBy(x: scale, y: scale)
        for layer in layers { Self.drawUpright(ctx, layer, in: CGRect(origin: .zero, size: Self.source)) }
        guard let image = ctx.makeImage() else { return nil }
        return RenderedFrame(image: image, opaqueBounds: Self.opaqueBounds(ctx, w, h, s))
    }

    // Sprite pixels (y-down) to view points (y-up) in a view of the canvas at `size`.
    static func spriteToView(size: CGFloat) -> CGAffineTransform {
        let k = petWidth / source.width * size
        return CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: (canvas.width - petWidth) / 2 * size, ty: (canvas.height - 26) * size)
    }

    // Bitmap memory is stored top row first, so rows here are already y-down.
    private static func opaqueBounds(_ ctx: CGContext, _ w: Int, _ h: Int, _ s: CGFloat) -> CGRect {
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return CGRect(origin: .zero, size: canvas) }
        let stride = ctx.bytesPerRow
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            let row = data + y * stride
            for x in 0..<w where row[x * 4 + 3] > 8 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                maxY = y
            }
        }
        if maxX < 0 { return CGRect(origin: .zero, size: canvas) }
        return CGRect(x: CGFloat(minX) / s, y: CGFloat(minY) / s,
                      width: CGFloat(maxX - minX + 1) / s, height: CGFloat(maxY - minY + 1) / s)
    }
}

// How a skin's arms look. Drawn arms use the three colours; an arm with a picture has it laid
// along the arm in strips, so it bends as he walks, climbs and dangles.
struct ArmLook {
    var fill = CGColor(srgbRed: 164 / 255, green: 85 / 255, blue: 49 / 255, alpha: 1)
    var ink = CGColor(srgbRed: 24 / 255, green: 9 / 255, blue: 4 / 255, alpha: 1)
    var mark = CGColor(srgbRed: 115 / 255, green: 40 / 255, blue: 5 / 255, alpha: 1)
    // [left, right]: drawn straight, shoulder on the left, top up. The left one is shown mirrored.
    var pictures: [CGImage?] = [nil, nil]
    var thickness: [CGFloat] = [90, 90]   // Sprite pixels.

    init(_ arms: SkinExtras.Arms? = nil) {
        guard let arms else { return }
        fill = Hex.color(arms.fill) ?? fill
        ink = Hex.color(arms.ink) ?? ink
        mark = Hex.color(arms.mark) ?? mark
        for i in 0..<2 {
            if let p = arms.pictures, i < p.count { pictures[i] = Hex.image(base64: p[i]) }
            if let t = arms.thickness, i < t.count, t[i] > 4 { thickness[i] = CGFloat(t[i]) }
        }
    }
}
