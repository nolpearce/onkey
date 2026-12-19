import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// A skin made in the skin builder is one PNG: the whole picture, shaped like Onkey.png, so older
// Onkeys can still wear it, plus a text chunk called "onkey-skin" holding these extras as JSON:
// where its eyes and mouth are, its eyelid and arm colours, pictures for its arms, and the
// builder's pieces so it can be opened and changed again. Assets/SkinBuilder/FORMAT.md describes
// it, and Windows/Source/SkinFile.cs reads the same thing.
struct SkinExtras: Codable {
    struct Eye: Codable { var x: Double; var y: Double; var radius: Double }
    // The middle of the top of his mouth, how wide it is (120 on the classic skin) and its turn.
    struct Mouth: Codable { var on: Bool; var x: Double; var y: Double; var width: Double; var angle: Double }
    struct Arms: Codable {
        var fill: String, ink: String, mark: String
        // Base64 PNGs for [left, right], each drawn straight with the shoulder on the left, or nil
        // for an arm drawn in the colours above.
        var pictures: [String?]?
        // How tall each picture is drawn (sprite pixels).
        var thickness: [Double]?
    }
    var onkeySkin = 1
    var name: String?
    var eyes: [Eye]?
    var lidColor: String?
    var mouth: Mouth?
    var arms: Arms?
    var recipe: SkinRecipe?

    static let keyword = "onkey-skin"

    static func read(from url: URL) -> SkinExtras? {
        guard let data = try? Data(contentsOf: url), let text = PNGText.read(data, keyword: keyword) else { return nil }
        return try? JSONDecoder().decode(SkinExtras.self, from: Data(text.utf8))
    }

    // The picture as a PNG with these extras in it.
    func png(_ picture: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, picture, nil)
        guard CGImageDestinationFinalize(dest), let json = try? JSONEncoder().encode(self),
              let text = String(data: json, encoding: .utf8) else { return nil }
        return PNGText.adding(text, keyword: Self.keyword, to: out as Data)
    }
}

// Reads and writes a tEXt chunk in a PNG (Latin-1 text, which JSON with base64 inside always is).
enum PNGText {
    static func read(_ data: Data, keyword: String) -> String? {
        let b = [UInt8](data)
        guard b.count > 8 else { return nil }
        var p = 8
        while p + 12 <= b.count {
            let length = Int(b[p]) << 24 | Int(b[p + 1]) << 16 | Int(b[p + 2]) << 8 | Int(b[p + 3])
            let type = String(bytes: b[(p + 4)..<(p + 8)], encoding: .ascii) ?? ""
            guard length >= 0, p + 12 + length <= b.count else { return nil }
            if type == "tEXt" {
                let body = b[(p + 8)..<(p + 8 + length)]
                if let zero = body.firstIndex(of: 0),
                   String(bytes: body[body.startIndex..<zero], encoding: .isoLatin1) == keyword {
                    return String(bytes: body[(zero + 1)...], encoding: .isoLatin1)
                }
            }
            if type == "IEND" { break }
            p += 12 + length
        }
        return nil
    }

    // The PNG with the text added just before its end.
    static func adding(_ text: String, keyword: String, to png: Data) -> Data {
        var body = Array(keyword.utf8) + [0]
        body += text.unicodeScalars.map { $0.value < 256 ? UInt8($0.value) : UInt8(ascii: "?") }
        var chunk: [UInt8] = []
        let n = UInt32(body.count)
        chunk += [UInt8(n >> 24 & 255), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)]
        let typed = Array("tEXt".utf8) + body
        chunk += typed
        let c = crc(typed)
        chunk += [UInt8(c >> 24 & 255), UInt8(c >> 16 & 255), UInt8(c >> 8 & 255), UInt8(c & 255)]
        var bytes = [UInt8](png)
        bytes.insert(contentsOf: chunk, at: max(8, bytes.count - 12))   // IEND is the last 12 bytes.
        return Data(bytes)
    }

    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    private static func crc(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 255)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}

enum Hex {
    static func color(_ hex: String?) -> CGColor? {
        guard var s = hex?.trimmingCharacters(in: .whitespaces) else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    static func string(_ color: CGColor) -> String {
        let c = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? [0, 0, 0]
        let v = (0..<3).map { Int((max(0, min(1, $0 < c.count ? c[$0] : 0)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", v[0], v[1], v[2])
    }

    static func image(base64: String?) -> CGImage? {
        guard var s = base64 else { return nil }
        if let comma = s.firstIndex(of: ","), s.hasPrefix("data:") { s = String(s[s.index(after: comma)...]) }
        guard let data = Data(base64Encoded: s) else { return nil }
        return SkinRecipe.decode(data)
    }
}

// MARK: The builder's pieces

// One picture in the builder, placed on Onkey in sprite pixels (y-down): x, y is its middle.
struct SkinPiece: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case body, extra, eye, mouth, hand, arm }
    var id = UUID()
    var kind: Kind
    var side = 0              // Eyes, hands and arms: 0 his left (on the left of the screen), 1 his right.
    var name: String
    var image: Data?          // PNG. An eye or mouth without one is drawn on the body.
    var x = 0.0, y = 0.0
    var scale = 1.0           // Arms: how tall the picture is drawn, as a share of its own height.
    var angle = 0.0           // Radians, clockwise on screen.
    var flip = false
    var front = true          // Extras: over his body (hats, glasses) or behind it (a cape, a tail).
}

struct SkinRecipe: Codable, Equatable {
    var name = "My Onkey"
    var pieces: [SkinPiece] = []
    var armFill = "#a45531", armInk = "#180904", armMark = "#732805"
    var pictureArms = false   // Arms from the arm pieces' pictures rather than drawn in the colours.
    var lidColor: String?     // nil: the colour of his forehead just above his left eye.
    var mouthOn = true

    static let size = CGSize(width: 1774, height: 887)

    // Classic Onkey in pieces, from Assets/SkinBuilder/Classic (made by make-pieces.py).
    static func classic(in assets: URL) -> SkinRecipe {
        func png(_ name: String) -> Data? {
            try? Data(contentsOf: assets.appendingPathComponent("SkinBuilder/Classic/\(name).png"))
        }
        var r = SkinRecipe()
        r.pieces = [
            SkinPiece(kind: .body, name: "Body", image: png("body"), x: 881, y: 507),
            SkinPiece(kind: .extra, name: "Hair tuft", image: png("hair"), x: 855, y: 117),
            SkinPiece(kind: .eye, side: 0, name: "Left eye", image: png("eye0"), x: 757.5, y: 526.5),
            SkinPiece(kind: .eye, side: 1, name: "Right eye", image: png("eye1"), x: 1058.5, y: 513),
            SkinPiece(kind: .mouth, name: "Mouth", x: 900, y: 696),
            SkinPiece(kind: .hand, side: 0, name: "Left hand", image: png("handL"), x: 131, y: 743.5),
            SkinPiece(kind: .hand, side: 1, name: "Right hand", image: png("handR"), x: 1646, y: 743.5),
            SkinPiece(kind: .arm, side: 0, name: "Left arm", image: png("armL")),
            SkinPiece(kind: .arm, side: 1, name: "Right arm", image: png("armR")),
        ]
        return r
    }

    static func decode(_ data: Data?) -> CGImage? {
        guard let data, let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // What the app keeps of each hand box: only past the wrist, as OnkeyRenderer cuts it.
    static func handKeep(_ side: Int) -> CGRect {
        let spec = ArmSpec.both[side], box = spec.handBox
        return side == 0 ? CGRect(x: box.minX, y: box.minY, width: spec.wrist.x - box.minX, height: box.height)
            : CGRect(x: spec.wrist.x, y: box.minY, width: box.maxX - spec.wrist.x, height: box.height)
    }

    // Pieces in the order they're drawn: extras behind, body, eyes, extras in front, hands.
    var drawingOrder: [SkinPiece] {
        let rank: (SkinPiece) -> Int = {
            switch $0.kind {
            case .extra: return $0.front ? 3 : 0
            case .body: return 1
            case .eye: return 2
            case .hand: return 4
            case .mouth, .arm: return 5
            }
        }
        return pieces.enumerated().sorted { (rank($0.1), $0.0) < (rank($1.1), $1.0) }.map(\.1)
            .filter { $0.kind != .mouth && $0.kind != .arm }
    }

    func piece(_ kind: SkinPiece.Kind, side: Int = 0) -> SkinPiece? {
        pieces.first { $0.kind == kind && $0.side == side }
    }

    static func footprint(of piece: SkinPiece, _ image: CGImage?) -> CGSize {
        if piece.kind == .mouth { return CGSize(width: 120 * piece.scale, height: 40 * piece.scale) }
        guard let image else { return CGSize(width: 140 * piece.scale, height: 130 * piece.scale) }
        return CGSize(width: CGFloat(image.width) * piece.scale, height: CGFloat(image.height) * piece.scale)
    }

    // Draws a piece into a y-down context in sprite pixels.
    static func draw(_ piece: SkinPiece, _ image: CGImage, in ctx: CGContext) {
        let size = Self.footprint(of: piece, image)
        ctx.saveGState()
        if piece.kind == .hand { ctx.clip(to: handKeep(piece.side)) }
        ctx.translateBy(x: piece.x, y: piece.y)
        ctx.rotate(by: piece.angle)
        ctx.scaleBy(x: piece.flip ? -1 : 1, y: -1)   // The image draws upright in a y-down context.
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        ctx.restoreGState()
    }

    // The whole picture, 1774 x 887, as a skin file holds it.
    func flatten(images: [UUID: CGImage]) -> CGImage? {
        let w = Int(Self.size.width), h = Int(Self.size.height)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        for p in drawingOrder { if let image = images[p.id] { Self.draw(p, image, in: ctx) } }
        return ctx.makeImage()
    }

    // Where each eye's pupil is looked for: the middle of the eye piece, as far out as its picture.
    func eyes(images: [UUID: CGImage]) -> [SkinExtras.Eye] {
        (0..<2).map { side in
            guard let p = piece(.eye, side: side) else {
                return side == 0 ? .init(x: 753, y: 525, radius: 75) : .init(x: 1056, y: 512, radius: 75)
            }
            let size = Self.footprint(of: p, images[p.id])
            return .init(x: p.x.rounded(), y: p.y.rounded(), radius: max(75, (max(size.width, size.height) / 2 + 6).rounded()))
        }
    }

    func extras(images: [UUID: CGImage], keepRecipe: Bool = true) -> SkinExtras {
        var e = SkinExtras()
        e.name = name
        e.eyes = eyes(images: images)
        e.lidColor = lidColor
        let m = piece(.mouth)
        e.mouth = .init(on: mouthOn, x: m?.x ?? 900, y: m?.y ?? 696, width: 120 * (m?.scale ?? 1), angle: m?.angle ?? 0)
        var arms = SkinExtras.Arms(fill: armFill, ink: armInk, mark: armMark)
        if pictureArms {
            arms.pictures = (0..<2).map { piece(.arm, side: $0)?.image?.base64EncodedString() }
            arms.thickness = (0..<2).map { side -> Double in
                guard let p = piece(.arm, side: side), let image = images[p.id] else { return 90 }
                return Double(image.height) * p.scale
            }
        }
        e.arms = arms
        if keepRecipe { e.recipe = self }
        return e
    }
}
