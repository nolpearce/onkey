import AppKit
import ImageIO
import UniformTypeIdentifiers

// A look Onkey can wear: a whole sprite the size of Onkey.png with his eyes, arms and hands in
// the same places, so the rig, blinking and watching eyes work on every skin. Besides Classic,
// skins are your own drawings: PNGs added from the Look tab, kept in
// ~/Library/Application Support/Onkey/Skins. The template for drawing one is in
// Assets/Skins/Template. Windows/Source/Skin.cs matches.
struct Skin {
    let id, name, caption: String
    let file: String           // Under Resources, or the full path of one of your own.
    let lidSample: CGRect      // Sprite pixels whose colour his eyelids take.
    let mouth: Bool            // Opens a mouth over his lips when he makes his sound.
    // Below his ears, his body ends here at each side and the rig's arms come out from under it.
    var bodyLeft: CGFloat = 606, bodyRight: CGFloat = 1150
    var isCustom = false

    static let classic = Skin(id: "classic", name: "Classic", caption: "good old Onkey", file: "Onkey.png",
                              lidSample: CGRect(x: 748, y: 405, width: 10, height: 10), mouth: true)
    static let builtIn = [classic]
    static let customPrefix = "custom:"
    static let width = 1774, height = 887

    // One of your own, drawn on the template: his body may reach the template's green lines,
    // and no mouth opens, since his face is whatever you drew.
    static func custom(_ url: URL) -> Skin {
        Skin(id: customPrefix + url.lastPathComponent, name: url.deletingPathExtension().lastPathComponent,
             caption: "your own drawing", file: url.path, lidSample: classic.lidSample, mouth: false,
             bodyLeft: 470, bodyRight: 1330, isCustom: true)
    }

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Onkey/Skins", isDirectory: true)
    }

    // Your own skins, by name. Any PNG put in the folder counts.
    static func customs() -> [Skin] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map(custom)
    }

    static var all: [Skin] { builtIn + customs() }

    static func find(_ id: String?) -> Skin { all.first { $0.id == id } ?? classic }

    // Makes the skins folder, with a copy of the drawing template in it, so the file picker
    // opens somewhere useful.
    static func prepareFolder(templateFrom resources: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let template = resources.appendingPathComponent("Skins/Template", isDirectory: true)
        let copy = folder.appendingPathComponent("Template", isDirectory: true)
        if fm.fileExists(atPath: template.path), !fm.fileExists(atPath: copy.path) {
            try? fm.copyItem(at: template, to: copy)
        }
    }

    // Copies a picture into the skins folder as a new skin, scaled to the sprite's size, once a
    // renderer has found his eyes in it. Returns the skin, or a few words on what's wrong.
    static func add(_ source: URL) -> Result<Skin, SkinError> {
        guard let src = CGImageSourceCreateWithURL(source as CFURL, nil),
              let picture = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return .failure(.unreadable) }
        let ratio = Double(picture.width) / Double(picture.height)
        guard abs(ratio - Double(width) / Double(height)) < 0.04 else { return .failure(.wrongSize) }
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .failure(.unreadable) }
        ctx.interpolationQuality = .high
        ctx.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let sized = ctx.makeImage() else { return .failure(.unreadable) }

        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let trial = fm.temporaryDirectory.appendingPathComponent("onkey-skin-\(UUID().uuidString).png")
        defer { try? fm.removeItem(at: trial) }
        guard write(sized, to: trial) else { return .failure(.cantSave) }
        guard OnkeyRenderer(spriteURL: trial, skin: custom(trial)) != nil else { return .failure(.noEyes) }

        var base = source.deletingPathExtension().lastPathComponent
            .components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined()
            .trimmingCharacters(in: .whitespaces)
        if base.isEmpty || base.lowercased() == "onkey" { base = "My skin" }
        base = String(base.prefix(24))
        var dest = folder.appendingPathComponent(base + ".png")
        var n = 2
        while fm.fileExists(atPath: dest.path) { dest = folder.appendingPathComponent("\(base) \(n).png"); n += 1 }
        do { try fm.copyItem(at: trial, to: dest) } catch {
            Log.error("Saving a new skin", error)
            return .failure(.cantSave)
        }
        return .success(custom(dest))
    }

    private static func write(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    // Moves one of your own skins to the Trash.
    static func remove(_ skin: Skin) {
        guard skin.isCustom else { return }
        do { try FileManager.default.trashItem(at: URL(fileURLWithPath: skin.file), resultingItemURL: nil) } catch {
            Log.error("Removing the \(skin.name) skin", error)
        }
    }
}

enum SkinError: Error {
    case unreadable, wrongSize, noEyes, cantSave

    // Short enough for the caption beside "Skin".
    var message: String {
        switch self {
        case .unreadable: return "couldn't open that picture"
        case .wrongSize: return "needs 1774 x 887, like the template"
        case .noEyes: return "couldn't find his eyes in it"
        case .cantSave: return "couldn't save it"
        }
    }
}
