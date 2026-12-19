import CoreGraphics
import Foundation
import ImageIO

// A look Onkey can wear: a whole sprite shaped like Onkey.png with his eyes, arms and hands in
// the same places, so the rig, blinking and watching eyes work on every skin. There's his own
// look and one you add yourself, drawn on Assets/Skins/Template. Windows/Source/Skin.cs matches.
struct Skin {
    let id, name, caption: String
    let url: URL
    let mouth: Bool            // Opens a mouth over his lips when he makes his sound.
    // Below his ears, his body ends here at each side and the rig's arms come out from under it.
    // Nil for a skin you add, whose body is measured from the picture.
    let body: (left: CGFloat, right: CGFloat)?
    // Made in the skin builder: where its eyes and mouth are, its colours and arm pictures.
    var extras: SkinExtras? = nil

    static let size = CGSize(width: 1774, height: 887)
    static let template = URL(string: "https://github.com/nolpearce/onkey/tree/main/Assets/Skins/Template")!

    static func classic(in assets: URL) -> Skin {
        Skin(id: "classic", name: "Classic", caption: "good old Onkey", url: assets.appendingPathComponent("Onkey.png"),
             mouth: true, body: (606, 1150))
    }

    // The skin you added. Its face could be anything, so no mouth opens over it unless it was made in
    // the skin builder, which says where the mouth goes.
    static func custom(at url: URL = customURL) -> Skin {
        let extras = SkinExtras.read(from: url)
        return Skin(id: "custom", name: extras?.name ?? "My skin", caption: extras == nil ? "one of a kind" : "built by you",
                    url: url, mouth: extras?.mouth?.on ?? false, body: nil, extras: extras)
    }

    // Kept outside the app, so updates leave it alone.
    static var customURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Onkey/Skins/custom.png")
    }
    static var hasCustom: Bool { FileManager.default.fileExists(atPath: customURL.path) }

    static func find(_ id: String?, in assets: URL) -> Skin {
        id == "custom" && hasCustom ? custom() : classic(in: assets)
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    // Checks a picture will work as a skin and keeps a copy of it as yours, replacing the last one.
    static func add(_ picture: URL) throws {
        let fm = FileManager.default, folder = customURL.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("new.png")
        try Data(contentsOf: picture).write(to: copy)
        defer { try? fm.removeItem(at: copy) }
        try check(copy)
        _ = try fm.replaceItemAt(customURL, withItemAt: copy)
    }

    static func check(_ url: URL) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int else {
            throw Problem("That file isn't a picture Onkey can open. Save it as a PNG.")
        }
        // Bigger is fine if it's the same shape; he's scaled to fit.
        guard w == h * 2, w >= Int(size.width), w <= Int(size.width) * 4 else {
            throw Problem("The picture is \(w) x \(h). It needs to be 1774 x 887, the size of the template.")
        }
        guard OnkeyRenderer.hasClearCorners(url) else {
            throw Problem("The picture has a solid background. Save it as a PNG with a transparent background, with the template's guides hidden.")
        }
        guard OnkeyRenderer(skin: custom(at: url)) != nil else {
            throw Problem("Onkey couldn't find both eyes. Each one needs a solid black pupil where the template marks it, with white all the way round and a coloured edge round the white.")
        }
    }
}
