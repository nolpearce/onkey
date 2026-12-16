import AppKit

// Draws the current frame and, when dragging is enabled, lets you pick Onkey up.
final class PetView: NSView {
    var onDrag: ((NSPoint) -> Void)?
    var onDragEnd: (() -> Void)?
    var onClick: (() -> Void)?
    private var grabMouse = NSPoint.zero, grabOrigin = NSPoint.zero, moved = false
    // Everything Onkey is drawn with (body, pupils, lids, mouth), so a bop squashes it all.
    private let content = CALayer()
    // His arms (drawn by the rig) behind his body, which bobs while he walks.
    private let arms = CALayer()
    private let body = CALayer()
    // His body and face, which lean and stretch together as he moves.
    private let torso = CALayer()
    private var lean = 0.0, stretch = 1.0, pivot = CGPoint.zero
    private var bodyLift: CGFloat = 0
    private var baseY: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        body.contentsGravity = .resize
        content.addSublayer(arms)
        content.addSublayer(torso)
        torso.addSublayer(body)
        layer?.addSublayer(content)
        layout()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.transform = CATransform3DIdentity
        content.frame = bounds
        arms.frame = bounds
        applyLean()
        body.frame = bounds.offsetBy(dx: 0, dy: bodyLift)
        setBase(baseY)
        CATransaction.commit()
    }

    func show(_ image: CGImage, scale: CGFloat) {
        body.contentsScale = scale
        body.contents = image
    }

    // Lifts his body (view points) while his hands stay planted.
    func setBodyLift(_ lift: CGFloat) {
        bodyLift = lift
        body.frame = bounds.offsetBy(dx: 0, dy: lift)
    }

    // Tips his body (and face) by lean radians, clockwise on screen, and stretches it taller by
    // stretch (narrowing to match), about pivot (view points).
    func setLean(_ lean: Double, stretch: Double, pivot: CGPoint) {
        if lean == self.lean && stretch == self.stretch && pivot == self.pivot { return }
        self.lean = lean; self.stretch = stretch; self.pivot = pivot
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyLean()
        CATransaction.commit()
    }

    private func applyLean() {
        torso.transform = CATransform3DIdentity
        torso.anchorPoint = CGPoint(x: bounds.width > 0 ? pivot.x / bounds.width : 0.5,
                                    y: bounds.height > 0 ? pivot.y / bounds.height : 0)
        torso.frame = bounds
        // Layer y runs upward, so turns go the other way.
        torso.transform = CATransform3DScale(CATransform3DMakeRotation(-CGFloat(lean), 0, 0, 1),
                                             CGFloat(2 - stretch), CGFloat(stretch), 1)
    }

    // One set of layers per arm: the brown inside, its ink outline, the hair mark, strips of the
    // arm's picture when it has one, and the hand.
    private var armLayers: [(fill: CAShapeLayer, ink: CAShapeLayer, mark: CAShapeLayer, strips: CALayer, hand: CALayer)] = []
    static let stripCount = 24

    // shapes, centerlines and poses are in sprite pixels (y-down); map takes them to view points.
    func showArms(_ shapes: [ArmShape], centerlines: [[CGPoint]], look: ArmLook, poses: [ArmPose], hands: [CGImage], smooth: Bool,
                  map: CGAffineTransform, pointsPerPixel k: CGFloat, contentsScale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        while armLayers.count < shapes.count {
            let fill = CAShapeLayer(), ink = CAShapeLayer(), mark = CAShapeLayer(), strips = CALayer(), hand = CALayer()
            mark.fillColor = nil
            mark.lineCap = .round
            hand.contentsGravity = .resize
            hand.minificationFilter = .trilinear
            for _ in 0..<Self.stripCount {
                let strip = CALayer()
                strip.contentsGravity = .resize
                strip.minificationFilter = .trilinear
                strips.addSublayer(strip)
            }
            for l in [fill, ink, mark, strips, hand] { arms.addSublayer(l) }
            armLayers.append((fill, ink, mark, strips, hand))
        }
        let t = map
        for (i, layers) in armLayers.enumerated() where i < shapes.count {
            let shape = shapes[i], spec = ArmSpec.both[i]
            let picture = i < look.pictures.count ? look.pictures[i] : nil
            layers.fill.isHidden = picture != nil
            layers.ink.isHidden = picture != nil
            layers.mark.isHidden = picture != nil
            layers.strips.isHidden = picture == nil
            layers.fill.fillColor = look.fill
            layers.ink.fillColor = look.ink
            layers.mark.strokeColor = look.mark
            if let picture, i < centerlines.count {
                layStrips(layers.strips, picture: picture, along: centerlines[i], out: spec.out,
                          thickness: i < look.thickness.count ? look.thickness[i] : 90, map: t, k: k, contentsScale: contentsScale)
            }
            let fill = CGMutablePath()
            fill.addLines(between: shape.fill, transform: t)
            fill.closeSubpath()
            layers.fill.path = fill
            let ink = CGMutablePath()
            for line in shape.ink { ink.addLines(between: line, transform: t); ink.closeSubpath() }
            layers.ink.path = ink
            let mark = CGMutablePath()
            mark.move(to: shape.markFrom, transform: t)
            mark.addLine(to: shape.markTo, transform: t)
            layers.mark.path = mark
            layers.mark.lineWidth = 7 * k
            // The hand turns about the wrist, from how it lies in the drawing.
            let box = spec.handBox
            let hand = layers.hand
            hand.contents = hands[i]
            hand.minificationFilter = smooth ? .trilinear : .linear
            hand.contentsScale = contentsScale
            hand.transform = CATransform3DIdentity
            hand.bounds = CGRect(x: 0, y: 0, width: box.width * k, height: box.height * k)
            hand.anchorPoint = CGPoint(x: (spec.wrist.x - box.minX) / box.width, y: (box.maxY - spec.wrist.y) / box.height)
            hand.position = poses[i].wrist.applying(t)
            // Layer y runs upward, so turns go the other way.
            hand.transform = CATransform3DMakeRotation(-CGFloat(poses[i].angle - spec.restAngle), 0, 0, 1)
        }
    }

    // Lays an arm's picture along its middle line: the picture is cut into equal strips from shoulder
    // to wrist, and each strip sits on its stretch of the line, turned to follow it, so the picture
    // bends with the arm. It runs on a little under the hand so no gap opens at the wrist.
    // The left arm's picture is mirrored, so both pictures are drawn the same way round.
    private func layStrips(_ strips: CALayer, picture: CGImage, along p: [CGPoint], out: Double, thickness: CGFloat,
                           map t: CGAffineTransform, k: CGFloat, contentsScale: CGFloat) {
        guard p.count > 1 else { return }
        var s: [CGFloat] = [0]
        for i in 1..<p.count { s.append(s[i - 1] + hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y)) }
        let total = s[p.count - 1], under: CGFloat = 12, length = total + under
        let n = strips.sublayers?.count ?? 0
        guard n > 0, total > 0 else { return }
        // The point and direction (radians, y-down) at a distance along the line.
        func at(_ d: CGFloat) -> (CGPoint, CGFloat) {
            var j = 1
            while j < p.count - 1 && s[j] < d { j += 1 }
            let a = p[j - 1], b = p[j], seg = max(1e-6, s[j] - s[j - 1])
            let angle = atan2(b.y - a.y, b.x - a.x)
            let u = (d - s[j - 1]) / seg   // Past the wrist this carries on straight.
            return (CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u), angle)
        }
        for (j, strip) in (strips.sublayers ?? []).enumerated() {
            let from = length * CGFloat(j) / CGFloat(n), to = length * CGFloat(j + 1) / CGFloat(n)
            let (mid, angle) = at((from + to) / 2)
            strip.contents = picture
            strip.contentsScale = contentsScale
            strip.contentsRect = CGRect(x: CGFloat(j) / CGFloat(n), y: 0, width: 1 / CGFloat(n), height: 1)
            strip.transform = CATransform3DIdentity
            // A hair wider than its stretch, so no seams show between strips.
            strip.bounds = CGRect(x: 0, y: 0, width: (to - from) * k + 0.8, height: thickness * k)
            strip.position = mid.applying(t)
            // Layer y runs upward, so turns go the other way.
            let turn = CATransform3DMakeRotation(-angle, 0, 0, 1)
            strip.transform = out < 0 ? CATransform3DScale(turn, 1, -1, 1) : turn
        }
    }

    // Where his base is (view points up from the bottom): squashing pivots there, so his
    // hands stay planted and the top of his head comes down.
    func setBase(_ y: CGFloat) {
        baseY = y
        let transform = content.transform
        content.transform = CATransform3DIdentity
        content.anchorPoint = CGPoint(x: 0.5, y: bounds.height > 0 ? y / bounds.height : 0)
        content.frame = bounds
        content.transform = transform
    }

    // squash: 0 normal ... 0.15 is 15% shorter.
    func setSquash(_ squash: CGFloat) {
        content.transform = CATransform3DMakeScale(1, 1 - squash, 1)
    }

    // The drawn pupils, as separate layers over blank eyes so they can follow the cursor.
    private var pupilLayers: [CALayer] = []

    // Centres are in view points (y-up); nil hides the pupils. pointsPerPixel converts
    // sprite pixels to view points at the current size.
    func showPupils(_ art: [Cutout], at centers: [CGPoint]?, pointsPerPixel k: CGFloat, contentsScale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let centers else {
            pupilLayers.forEach { $0.isHidden = true }
            return
        }
        while pupilLayers.count < art.count {
            let pupil = CALayer()
            pupil.contentsGravity = .resize
            pupil.minificationFilter = .trilinear
            torso.addSublayer(pupil)
            pupilLayers.append(pupil)
        }
        for (i, pupil) in pupilLayers.enumerated() where i < centers.count {
            let a = art[i], s = k * OnkeyRenderer.pupilScale
            pupil.isHidden = false
            pupil.contents = a.image
            pupil.contentsScale = contentsScale
            pupil.bounds = CGRect(x: 0, y: 0, width: a.rect.width * s, height: a.rect.height * s)
            // Pin the pupil's ink centre to the gaze point (layer y runs upward).
            pupil.anchorPoint = CGPoint(x: (a.center.x - a.rect.minX) / a.rect.width,
                                        y: (a.rect.maxY - a.center.y) / a.rect.height)
            pupil.position = centers[i]
        }
    }

    // One eyelid per eye, clipped to the inside of the eye outline so it never paints
    // over the outline or the muzzle. Lids sit above the pupils.
    private var lids: [(clip: CALayer, skin: CAShapeLayer, ink: CALayer, lash: CAShapeLayer, crease: CAShapeLayer)] = []

    // frames: each eye's cut-out rect in view points; closure: 0 open ... 1 shut.
    func showLids(_ interiors: [Cutout], frames: [CGRect], closure: [CGFloat], color: CGColor,
                  pointsPerPixel k: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        while lids.count < interiors.count {
            let clip = CALayer(), mask = CALayer(), skin = CAShapeLayer()
            let ink = CALayer(), lash = CAShapeLayer(), crease = CAShapeLayer()
            mask.contents = interiors[lids.count].image
            mask.contentsGravity = .resize
            clip.mask = mask
            // Above the pupils, whichever was added first.
            clip.zPosition = 1
            ink.zPosition = 2
            let inkColor = CGColor(srgbRed: 0.16, green: 0.08, blue: 0.05, alpha: 1)
            lash.fillColor = inkColor
            crease.fillColor = inkColor
            clip.addSublayer(skin)
            // The ink lines sit outside the clip so their tapered ends can meet the outline.
            ink.addSublayer(crease)
            ink.addSublayer(lash)
            torso.addSublayer(clip)
            torso.addSublayer(ink)
            lids.append((clip, skin, ink, lash, crease))
        }
        for (i, lid) in lids.enumerated() {
            let c = i < closure.count ? closure[i] : 0
            lid.clip.isHidden = c <= 0.01
            lid.ink.isHidden = lid.clip.isHidden
            guard !lid.clip.isHidden, i < frames.count else { continue }
            let f = frames[i], w = f.width, h = f.height
            lid.clip.frame = f
            lid.ink.frame = f
            lid.clip.mask?.frame = CGRect(origin: .zero, size: f.size)
            // Set every time, since a new skin brings new eyes.
            if i < interiors.count { lid.clip.mask?.contents = interiors[i].image }
            lid.skin.fillColor = color
            // The lid's lower edge sags in the middle like a drawn eyelid. Layer y runs upward.
            let sag = h * 0.14
            let edgeY = h * (1 - c * 1.15) + sag * c
            let skin = CGMutablePath()
            skin.move(to: CGPoint(x: -2, y: h + 2))
            skin.addLine(to: CGPoint(x: w + 2, y: h + 2))
            skin.addLine(to: CGPoint(x: w + 2, y: edgeY))
            skin.addQuadCurve(to: CGPoint(x: -2, y: edgeY), control: CGPoint(x: w / 2, y: edgeY - 2 * sag))
            skin.closeSubpath()
            lid.skin.path = skin
            // The lash line follows the lid down, resting a little below the middle when shut.
            // It spans the eye's width at that height, overlapping the outline a touch.
            let lineY = max(edgeY, h * 0.44)
            let half = chord(at: lineY, w: w, h: h) + w * 0.03
            lid.lash.path = Self.inkStroke(from: CGPoint(x: w / 2 - half, y: lineY), to: CGPoint(x: w / 2 + half, y: lineY),
                                           sag: sag, width: 14 * k, wobble: 1.6 * k, seed: Double(i) * 3.1)
            // A faint crease above the shut lid.
            let creaseY = lineY + h * 0.2
            let creaseHalf = chord(at: creaseY, w: w, h: h) * 0.55
            lid.crease.opacity = Float(max(0, (c - 0.6) / 0.4)) * 0.55
            lid.crease.path = Self.inkStroke(from: CGPoint(x: w / 2 - creaseHalf, y: creaseY),
                                             to: CGPoint(x: w / 2 + creaseHalf, y: creaseY),
                                             sag: sag * 0.6, width: 5.5 * k, wobble: 0.8 * k, seed: Double(i) * 3.1 + 7)
        }
    }

    // The open mouth, drawn over the seam between his lips.
    private var mouth: (hole: CAShapeLayer, tongue: CAShapeLayer)?

    // open: 0 shut ... 1 fully open. spriteToView maps sprite pixels to view points. place puts the
    // classic mouth (whose top middle is at 900, 696) where the skin has it.
    func showMouth(open: CGFloat, spriteToView: CGAffineTransform,
                   place: (x: CGFloat, y: CGFloat, scale: CGFloat, angle: CGFloat) = (900, 696, 1, 0)) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if mouth == nil {
            let hole = CAShapeLayer(), tongue = CAShapeLayer()
            hole.fillColor = CGColor(srgbRed: 0.05, green: 0.03, blue: 0.03, alpha: 1)
            tongue.fillColor = CGColor(srgbRed: 0.78, green: 0.16, blue: 0.16, alpha: 1)
            hole.zPosition = 3
            hole.addSublayer(tongue)
            torso.addSublayer(hole)
            mouth = (hole, tongue)
        }
        guard let mouth else { return }
        mouth.hole.isHidden = open <= 0.02
        guard !mouth.hole.isHidden else { return }
        var t = CGAffineTransform(translationX: -900, y: -696)
            .concatenating(CGAffineTransform(scaleX: place.scale, y: place.scale))
            .concatenating(CGAffineTransform(rotationAngle: place.angle))
            .concatenating(CGAffineTransform(translationX: place.x, y: place.y))
            .concatenating(spriteToView)
        // Seam between the lips in Onkey.png: lowest at (900, 701), rising to the sides.
        let depth = 52 * open, width = 120 + 50 * open
        mouth.hole.path = Self.mouthShape(centerX: 900, top: 696, width: width, depth: depth, transform: &t)
        // A red tongue fills the top of the opening once there is room, as in the cartoon.
        mouth.tongue.isHidden = depth < 16
        mouth.tongue.path = Self.mouthShape(centerX: 900, top: 703, width: width - 26, depth: depth * 0.5,
                                            transform: &t)
    }

    // A flat-topped, round-bottomed opening in sprite pixels (y-down), whose top edge
    // follows the gentle sag of the lip seam.
    private static func mouthShape(centerX cx: CGFloat, top: CGFloat, width w: CGFloat, depth: CGFloat,
                                   transform t: inout CGAffineTransform) -> CGPath {
        let path = CGMutablePath()
        let left = CGPoint(x: cx - w / 2, y: top), right = CGPoint(x: cx + w / 2, y: top)
        let bottom = CGPoint(x: cx, y: top + 5 + depth)
        path.move(to: left, transform: t)
        path.addQuadCurve(to: right, control: CGPoint(x: cx, y: top + 10), transform: t)
        path.addCurve(to: bottom, control1: CGPoint(x: right.x, y: top + depth * 0.9),
                      control2: CGPoint(x: cx + w * 0.28, y: bottom.y), transform: t)
        path.addCurve(to: left, control1: CGPoint(x: cx - w * 0.28, y: bottom.y),
                      control2: CGPoint(x: left.x, y: top + depth * 0.9), transform: t)
        path.closeSubpath()
        return path
    }

    // Half the width of a round eye filling w x h, at height y.
    private func chord(at y: CGFloat, w: CGFloat, h: CGFloat) -> CGFloat {
        let r = min(w, h) / 2, dy = y - h / 2
        return abs(dy) >= r ? 0 : (r * r - dy * dy).squareRoot()
    }

    // A brush-like ink line along a sagging curve: thick in the middle, tapering to
    // fine points, with a fixed wobble so it looks hand-drawn rather than ruled.
    private static func inkStroke(from a: CGPoint, to b: CGPoint, sag: CGFloat, width: CGFloat,
                                  wobble: CGFloat, seed: Double) -> CGPath {
        let control = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - 2 * sag)
        let steps = 28
        var upper: [CGPoint] = [], lower: [CGPoint] = []
        for n in 0...steps {
            let t = CGFloat(n) / CGFloat(steps), u = 1 - t
            let p = CGPoint(x: u * u * a.x + 2 * u * t * control.x + t * t * b.x,
                            y: u * u * a.y + 2 * u * t * control.y + t * t * b.y)
            let d = CGPoint(x: 2 * u * (control.x - a.x) + 2 * t * (b.x - control.x),
                            y: 2 * u * (control.y - a.y) + 2 * t * (b.y - control.y))
            let len = max(0.0001, (d.x * d.x + d.y * d.y).squareRoot())
            let normal = CGPoint(x: -d.y / len, y: d.x / len)
            let td = Double(t)
            let jitter = wobble * CGFloat(sin(td * 11 + seed) * 0.6 + sin(td * 23 + seed * 1.7) * 0.4)
            let half = width / 2 * CGFloat(pow(sin(td * .pi), 0.7)) * CGFloat(0.85 + 0.15 * sin(td * 17 + seed))
            upper.append(CGPoint(x: p.x + normal.x * (jitter + half), y: p.y + normal.y * (jitter + half)))
            lower.append(CGPoint(x: p.x + normal.x * (jitter - half), y: p.y + normal.y * (jitter - half)))
        }
        let path = CGMutablePath()
        path.addLines(between: upper + lower.reversed())
        path.closeSubpath()
        return path
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        grabMouse = NSEvent.mouseLocation
        grabOrigin = window?.frame.origin ?? .zero
        moved = false
    }
    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        let dx = now.x - grabMouse.x, dy = now.y - grabMouse.y
        if !moved && abs(dx) + abs(dy) < 3 { return }
        moved = true
        onDrag?(NSPoint(x: grabOrigin.x + dx, y: grabOrigin.y + dy))
    }
    override func mouseUp(with event: NSEvent) {
        if moved { onDragEnd?() } else { onClick?() }
    }
}
