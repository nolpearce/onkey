import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The skin builder: a window where you put Onkey together from pictures. Each piece (his body,
// hair and other extras, each eye, each hand, each arm) is its own PNG that you drag, resize and
// turn on a big canvas, while a live Onkey beside it walks, climbs and dangles in the skin as it
// stands. Arm pictures are drawn straight and bend along his arms as he moves. "Wear it" saves
// the skin as one PNG (see SkinFile.swift) and puts it on him; the PNG opens again here later.
final class SkinBuilderWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: BuilderModel
    var onClose: (() -> Void)?

    init(app: OnkeyApp, assets: URL) {
        model = BuilderModel(app: app, assets: assets)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Build a skin"
        window.minSize = NSSize(width: 980, height: 640)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BuilderView(model: model))
        window.delegate = self
        window.center()
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
}

enum PreviewMode: String, CaseIterable {
    case rest = "Resting", walk = "Walking", climb = "Climbing", carried = "Carried"
}

final class BuilderModel: ObservableObject {
    unowned let app: OnkeyApp
    let assets: URL
    @Published var recipe: SkinRecipe { didSet { if recipe != oldValue { changed() } } }
    @Published var selected: UUID?
    @Published private(set) var problems: [String] = []
    @Published private(set) var preview: OnkeyRenderer?
    @Published private(set) var canUndo = false, canRedo = false
    @Published var mode = PreviewMode.walk
    @Published var playing = true
    @Published var scrub = 0.0           // 0 ... 1 through the preview's loop, while paused.
    @Published var talks = 0             // Goes up to make him say oooo in the preview.
    @Published var guides = true
    @Published var status = ""
    private var undoStack: [SkinRecipe] = [], redoStack: [SkinRecipe] = []
    private var dragStart: SkinRecipe?
    private var cache: [UUID: (data: Data, image: CGImage)] = [:]
    private var pending: DispatchWorkItem?
    private var generation = 0

    init(app: OnkeyApp, assets: URL) {
        self.app = app
        self.assets = assets
        // Picks up where you left off if the skin he's wearing came from here.
        if app.skin.id == "custom", let mine = app.skin.extras?.recipe { recipe = mine } else { recipe = SkinRecipe.classic(in: assets) }
        changed()
    }

    // MARK: Pictures

    func image(_ piece: SkinPiece) -> CGImage? { cache[piece.id]?.image }

    var images: [UUID: CGImage] { cache.mapValues(\.image) }

    private func syncImages() {
        var fresh: [UUID: (data: Data, image: CGImage)] = [:]
        for p in recipe.pieces {
            guard let data = p.image else { continue }
            if let old = cache[p.id], old.data == data { fresh[p.id] = old; continue }
            if let image = SkinRecipe.decode(data) { fresh[p.id] = (data, image) }
        }
        cache = fresh
    }

    // MARK: Editing

    // One undoable change.
    func edit(_ change: (inout SkinRecipe) -> Void) {
        var r = recipe
        change(&r)
        guard r != recipe else { return }
        push(recipe)
        recipe = r
    }

    func editPiece(_ id: UUID, _ change: (inout SkinPiece) -> Void) {
        edit { r in if let i = r.pieces.firstIndex(where: { $0.id == id }) { change(&r.pieces[i]) } }
    }

    private func push(_ r: SkinRecipe) {
        undoStack.append(r)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack = []
        canUndo = true; canRedo = false
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(recipe)
        recipe = last
        canUndo = !undoStack.isEmpty; canRedo = true
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(recipe)
        recipe = next
        canUndo = true; canRedo = !redoStack.isEmpty
    }

    // A drag changes the recipe live and counts as one change when it ends.
    func beginDrag() { if dragStart == nil { dragStart = recipe } }
    func drag(_ id: UUID, _ change: (inout SkinPiece) -> Void) {
        if let i = recipe.pieces.firstIndex(where: { $0.id == id }) { change(&recipe.pieces[i]) }
    }
    func endDrag() {
        if let start = dragStart, start != recipe { push(start) }
        dragStart = nil
    }

    // MARK: Pieces

    var selectedPiece: SkinPiece? { recipe.pieces.first { $0.id == selected } }

    // The list beside the canvas, in a steady order.
    var listed: [SkinPiece] {
        let order: [SkinPiece.Kind] = [.body, .extra, .eye, .mouth, .hand, .arm]
        return recipe.pieces.enumerated().sorted {
            (order.firstIndex(of: $0.1.kind) ?? 0, $0.1.side, $0.0) < (order.firstIndex(of: $1.1.kind) ?? 0, $1.1.side, $1.0)
        }.map(\.1)
    }

    private func pickPicture(_ message: String, many: Bool = false) -> [URL] {
        NSApp.activate(ignoringOtherApps: true)
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.png, .jpeg, .gif, .tiff, .heic]
        picker.allowsMultipleSelection = many
        picker.message = message
        return picker.runModal() == .OK ? picker.urls : []
    }

    // A picture as PNG data, so every piece is stored the same way.
    private static func pngData(_ url: URL) -> (Data, CGImage)? {
        guard let data = try? Data(contentsOf: url), let image = SkinRecipe.decode(data) else { return nil }
        if url.pathExtension.lowercased() == "png" { return (data, image) }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return (png, image)
    }

    // Sizes and places a new picture so it lands about where that piece goes.
    private static func fit(_ p: inout SkinPiece, _ image: CGImage) {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        p.angle = 0; p.flip = false
        switch p.kind {
        case .body:
            if abs(w / h - 2) < 0.01 { p.scale = 1774 / w; p.x = 887; p.y = 443.5 }
            else { p.scale = min(1328 / w, 670 / h); p.x = 881; p.y = 507 }
        case .eye: p.scale = 150 / max(w, h)
        case .hand:
            let box = ArmSpec.both[p.side].handBox
            p.scale = min(box.width / w, box.height / h); p.x = box.midX; p.y = box.midY
        case .arm: p.scale = 90 / h
        case .extra: p.scale = min(1, 320 / max(w, h))
        case .mouth: break
        }
    }

    func choosePicture(for id: UUID) {
        guard let piece = recipe.pieces.first(where: { $0.id == id }) else { return }
        let hint = piece.kind == .arm ? "Choose a picture of the arm drawn straight, shoulder on the left and wrist on the right."
            : piece.kind == .eye ? "Choose a picture of the eye: a solid black pupil in the middle, white all round it, then a coloured edge."
            : "Choose a picture for \(piece.name.lowercased())."
        guard let url = pickPicture(hint).first, let picked = Self.pngData(url) else { return }
        editPiece(id) { p in
            p.image = picked.0
            Self.fit(&p, picked.1)
        }
        if piece.kind == .arm { recipe.pictureArms = true }
        status = piece.kind == .arm ? "Press Walking or Climbing to see the arm bend." : ""
    }

    func addExtras() {
        let picked = pickPicture("Choose pictures to add: hair, a hat, glasses, anything.", many: true)
        guard !picked.isEmpty else { return }
        edit { r in
            for (n, url) in picked.enumerated() {
                guard let picked = Self.pngData(url) else { continue }
                var p = SkinPiece(kind: .extra, name: String(url.deletingPathExtension().lastPathComponent.prefix(30)), image: picked.0,
                                  x: 887, y: 150 + Double(n) * 30)
                Self.fit(&p, picked.1)
                p.x = 887; p.y = 150 + Double(n) * 30
                r.pieces.append(p)
                selected = p.id
            }
        }
    }

    func act(_ action: String, on id: UUID) {
        guard let piece = recipe.pieces.first(where: { $0.id == id }) else { return }
        switch action {
        case "pick": choosePicture(for: id)
        case "clear":
            if piece.kind == .extra { edit { $0.pieces.removeAll { $0.id == id } }; selected = nil }
            else { editPiece(id) { $0.image = nil; $0.scale = 1 } }
        case "flip": editPiece(id) { $0.flip.toggle() }
        case "straight": editPiece(id) { $0.angle = 0 }
        case "layer": editPiece(id) { $0.front.toggle() }
        case "mirror":
            // The other side gets the same picture, mirrored and placed to match.
            edit { r in
                guard let i = r.pieces.firstIndex(where: { $0.kind == piece.kind && $0.side != piece.side }) else { return }
                r.pieces[i].image = piece.image
                r.pieces[i].scale = piece.scale
                r.pieces[i].angle = -piece.angle
                r.pieces[i].y = piece.y
                switch piece.kind {
                case .arm: r.pieces[i].flip = piece.flip
                case .hand:
                    r.pieces[i].flip = !piece.flip
                    let a = ArmSpec.both[piece.side].handBox, b = ArmSpec.both[r.pieces[i].side].handBox
                    r.pieces[i].x = b.midX - (piece.x - a.midX)
                default:
                    r.pieces[i].flip = !piece.flip
                    r.pieces[i].x = 2 * 907.5 - piece.x   // His face is centred on x 907.5.
                }
            }
        default: break
        }
    }

    // MARK: Files

    func startOver() {
        edit { $0 = SkinRecipe.classic(in: assets) }
        selected = nil
        status = "Back to classic Onkey. Undo brings your skin back."
    }

    func open() {
        guard let url = pickPicture("Open a skin: one made here, or a 1774 x 887 skin drawn on the template.").first else { return }
        if let saved = SkinExtras.read(from: url)?.recipe {
            edit { $0 = saved }
            selected = nil
            status = "Opened \(saved.name)."
            return
        }
        guard let picked = Self.pngData(url) else { status = "That file isn't a picture Onkey can open."; return }
        // A skin drawn on the template: the whole picture is his body, with the eyes where the template has them.
        var r = SkinRecipe.classic(in: assets)
        r.name = String(url.deletingPathExtension().lastPathComponent.prefix(40))
        r.pieces.removeAll { $0.kind == .extra || $0.kind == .hand }
        for i in r.pieces.indices {
            switch r.pieces[i].kind {
            case .body:
                r.pieces[i].image = picked.0
                Self.fit(&r.pieces[i], picked.1)
            case .eye:
                r.pieces[i].image = nil
                r.pieces[i].scale = 1
                r.pieces[i].x = r.pieces[i].side == 0 ? 753 : 1056
                r.pieces[i].y = r.pieces[i].side == 0 ? 525 : 512
            default: break
            }
        }
        edit { $0 = r }
        selected = nil
        status = "Opened as one picture. Its eyes and hands stay as drawn; add pieces on top."
    }

    private func skinPNG() -> Data? {
        let imgs = images
        guard let flat = recipe.flatten(images: imgs) else { return nil }
        return recipe.extras(images: imgs).png(flat)
    }

    func saveCopy() {
        guard let png = skinPNG() else { status = "Couldn't make the skin's picture."; return }
        NSApp.activate(ignoringOtherApps: true)
        let saver = NSSavePanel()
        saver.allowedContentTypes = [.png]
        saver.nameFieldStringValue = recipe.name.replacingOccurrences(of: "/", with: "-") + ".png"
        saver.message = "Save the skin as one PNG. You can open it here again, or give it to a friend."
        guard saver.runModal() == .OK, let url = saver.url else { return }
        do { try png.write(to: url); status = "Saved \(url.lastPathComponent)." }
        catch { status = "Couldn't save it: \(error.localizedDescription)" }
    }

    func wear() {
        guard let png = skinPNG() else { status = "Couldn't make the skin's picture."; return }
        do {
            try app.wearBuiltSkin(png)
            status = "He's wearing \(recipe.name) now."
        } catch {
            status = error.localizedDescription
        }
    }

    // MARK: Preview and checks

    private func changed() {
        syncImages()
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rebuild() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    // Draws the skin as Onkey would wear it, off the main thread, and checks it.
    private func rebuild() {
        generation += 1
        let gen = generation, r = recipe, imgs = images
        guard let flat = r.flatten(images: imgs), let png = r.extras(images: imgs, keepRecipe: false).png(flat) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("onkey-builder-\(ProcessInfo.processInfo.processIdentifier)-\(gen).png")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            try? png.write(to: url)
            let renderer = OnkeyRenderer(skin: .custom(at: url))
            try? FileManager.default.removeItem(at: url)
            let problems = Self.check(flat: flat, recipe: r, renderer: renderer)
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { return }
                if let renderer { self.preview = renderer }
                self.problems = problems
            }
        }
    }

    // The same things Onkey needs from a skin, said in words.
    private static func check(flat: CGImage, recipe: SkinRecipe, renderer: OnkeyRenderer?) -> [String] {
        var out: [String] = []
        let w = flat.width, h = flat.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return out }
        ctx.draw(flat, in: CGRect(x: 0, y: 0, width: w, height: h))
        let row = ctx.bytesPerRow
        // Memory runs top row first, like the sprite.
        func alpha(_ x: Int, _ y: Int) -> Int { x < 0 || y < 0 || x >= w || y >= h ? 0 : Int(data[y * row + x * 4 + 3]) }
        func dark(_ x: Int, _ y: Int) -> Bool {
            let p = data + y * row + x * 4
            return alpha(x, y) > 100 && Int(max(p[0], p[1], p[2])) < 200
        }
        if renderer == nil {
            var named = false
            for (side, eye) in recipe.eyes(images: [:]).enumerated() {
                let x = Int(eye.x), y = Int(eye.y)
                if !(x >= 0 && y >= 0 && x < w && y < h && dark(x, y)) {
                    out.append("\(side == 0 ? "Left" : "Right") eye: its middle (the blue +) needs to sit on a solid black pupil.")
                    named = true
                }
            }
            if !named { out.append("An eye's pupil needs white all the way round it, then a coloured edge round the white.") }
        }
        for (x0, x1) in [(620, 680), (1095, 1150)] {
            var holes = 0
            for y in 780..<830 { for x in x0..<x1 where alpha(x, y) < 200 { holes += 1 } }
            if holes > 50 { out.append("His body needs to cover the red boxes low down, where his arms join him."); break }
        }
        if recipe.pictureArms {
            for side in 0..<2 where recipe.piece(.arm, side: side)?.image == nil {
                out.append("Give his \(side == 0 ? "left" : "right") arm a picture, or switch his arms back to drawn.")
            }
        }
        return out
    }
}

// MARK: Window

struct BuilderView: View {
    @ObservedObject var model: BuilderModel

    var body: some View {
        ZStack {
            JungleBackdrop()
            VStack(alignment: .leading, spacing: 10) {
                header
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        BuilderCanvas(model: model)
                            .aspectRatio(SkinRecipe.size.width / SkinRecipe.size.height, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .padding(10)
                            .background(SketchBox(radius: 14, seed: 3, fill: Jungle.paper, line: 2.2))
                        HStack(spacing: 10) {
                            LeafSwitch(isOn: $model.guides, label: "Guides")
                            Text("Guides").font(Jungle.chip).foregroundColor(Jungle.paper)
                            Text(tip).font(Jungle.small).foregroundColor(Jungle.paper.opacity(0.85)).lineLimit(2)
                        }
                        if !model.status.isEmpty {
                            Text(model.status).font(Jungle.chip).foregroundColor(Jungle.ink)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(SketchBox(radius: 10, seed: 9, fill: Jungle.banana, line: 1.8))
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minWidth: 560, maxWidth: .infinity)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            card(seed: 21) { PreviewCard(model: model) }
                            if !model.problems.isEmpty || model.preview != nil { card(seed: 22) { checks } }
                            card(seed: 23) { PiecesCard(model: model) }
                            card(seed: 24) { LooksCard(model: model) }
                        }
                        .padding(.bottom, 10)
                    }
                    .frame(width: 350)
                }
            }
            .padding(14)
        }
    }

    private var tip: String {
        guard let p = model.selectedPiece else { return "Click a piece to move it. The yellow dot resizes it, the green dot turns it." }
        switch p.kind {
        case .arm: return "Arms follow his bones, so they don't move here. Change the picture and thickness on the right."
        case .eye: return "The pupil is found at the blue +, so keep the + on the black of the eye."
        case .mouth: return "His mouth opens downward from the red line when he says oooo."
        case .hand: return "Only the part past the purple dashes is kept: that's the hand. The rest is arm."
        default: return "x \(Int(p.x)), y \(Int(p.y)), \(Int((p.scale * 100).rounded()))%, turned \(Int((p.angle * 180 / .pi).rounded()))°"
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Build a skin").font(Jungle.hand(26, bold: true)).foregroundColor(Jungle.paper)
            TextField("Name", text: Binding(get: { model.recipe.name }, set: { name in model.edit { $0.name = name } }))
                .textFieldStyle(.roundedBorder).frame(width: 180)
            Spacer(minLength: 0)
            SignButton(title: "Undo", small: true) { model.undo() }.disabled(!model.canUndo)
            SignButton(title: "Redo", small: true) { model.redo() }.disabled(!model.canRedo)
            SignButton(title: "Start over", small: true) { model.startOver() }
            SignButton(title: "Open…", small: true) { model.open() }
            SignButton(title: "Save a copy…", small: true) { model.saveCopy() }
            SignButton(title: "Wear it") { model.wear() }
        }
    }

    private var checks: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.problems.isEmpty ? "Ready to wear" : "To fix").font(Jungle.label).foregroundColor(Jungle.ink)
            if model.problems.isEmpty {
                Text("His eyes are found, his arms join him, and his mouth is placed.").font(Jungle.small).foregroundColor(Jungle.faded)
            }
            ForEach(model.problems, id: \.self) { p in
                HStack(alignment: .top, spacing: 6) {
                    Circle().fill(Jungle.berry).frame(width: 9, height: 9).padding(.top, 4)
                    Text(p).font(Jungle.small).foregroundColor(Jungle.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func card<Content: View>(seed: Int, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(SketchBox(radius: 14, seed: seed, fill: Jungle.paper, line: 2.2))
    }
}

// The live Onkey and how he's moving.
struct PreviewCard: View {
    @ObservedObject var model: BuilderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Live Onkey").font(Jungle.label).foregroundColor(Jungle.ink)
            PreviewHost(model: model)
                .frame(height: 300)
                .background(RoundedRectangle(cornerRadius: 10).fill(LinearGradient(colors: [Jungle.leafDark, Jungle.leafBack],
                                                                                  startPoint: .top, endPoint: .bottom)))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Chips(options: PreviewMode.allCases.map { (name: $0.rawValue, value: $0.rawValue) }, selected: model.mode.rawValue) {
                model.mode = PreviewMode(rawValue: $0) ?? .walk
                model.playing = true
            }
            HStack(spacing: 8) {
                SignButton(title: model.playing ? "Pause" : "Play", small: true) { model.playing.toggle() }
                VineSlider("Scrub", value: model.scrub, range: 0...1) { v in
                    model.playing = false
                    model.scrub = v
                }
                .frame(height: 30)
                SignButton(title: "Say oooo", small: true) { model.talks += 1 }
            }
        }
    }
}

// The pieces, and what you can do to the one that's picked.
struct PiecesCard: View {
    @ObservedObject var model: BuilderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Pieces").font(Jungle.label).foregroundColor(Jungle.ink)
                Spacer()
                SignButton(title: "+ Add hair, hat…", small: true) { model.addExtras() }
            }
            ForEach(model.listed) { p in
                let on = p.id == model.selected
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        thumbnail(p)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(p.name).font(Jungle.chip).foregroundColor(Jungle.ink)
                            Text(note(p)).font(Jungle.small).foregroundColor(Jungle.faded).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    if on {
                        Chips(options: actions(p), selected: "") { model.act($0, on: p.id) }
                    }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 10).fill(on ? Color.white.opacity(0.55) : Jungle.pod.opacity(0.45)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Jungle.ink : Color.clear, lineWidth: 1.5))
                .contentShape(Rectangle())
                .onTapGesture { model.selected = p.id }
            }
        }
    }

    private func thumbnail(_ p: SkinPiece) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.7))
            if let image = model.image(p) {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit).padding(3)
            } else {
                Text(p.kind == .mouth ? "〰" : "+").font(Jungle.label).foregroundColor(Jungle.faded)
            }
        }
        .frame(width: 44, height: 44)
    }

    private func note(_ p: SkinPiece) -> String {
        switch p.kind {
        case .body: return "Head, ears, muzzle and tummy"
        case .extra: return p.front ? "In front of his body" : "Behind his body"
        case .eye: return p.image == nil ? "Drawn on the body, at the blue +" : "Black pupil, white round it"
        case .mouth: return model.recipe.mouthOn ? "Opens when he says oooo" : "Stays shut"
        case .hand: return "Turns at his wrist"
        case .arm:
            return !model.recipe.pictureArms ? "Drawn in the arm colours" : p.image == nil ? "Needs a picture" : "Bends along his arm"
        }
    }

    private func actions(_ p: SkinPiece) -> [(name: String, value: String)] {
        var a: [(name: String, value: String)] = []
        if p.kind != .mouth { a.append((p.image == nil ? "Choose picture" : "New picture", "pick")) }
        if p.kind == .extra { a.append(("Delete", "clear")) }
        if (p.kind == .eye || p.kind == .hand) && p.image != nil { a.append(("Use the body's", "clear")) }
        if p.kind != .arm { a.append(("Flip", "flip")); a.append(("Straighten", "straight")) }
        if p.kind == .arm { a.append(("Flip upside down", "flip")) }
        if p.kind == .extra { a.append((p.front ? "Put behind" : "Put in front", "layer")) }
        if p.kind == .eye || p.kind == .hand || p.kind == .arm { a.append(("Copy to the other side", "mirror")) }
        return a
    }
}

// Arm colours or pictures, eyelids and mouth.
struct LooksCard: View {
    @ObservedObject var model: BuilderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Arms").font(Jungle.label).foregroundColor(Jungle.ink)
            Chips(options: [("Drawn", "drawn"), ("Pictures", "pictures")], selected: model.recipe.pictureArms ? "pictures" : "drawn") { v in
                model.edit { $0.pictureArms = v == "pictures" }
            }
            if model.recipe.pictureArms {
                ForEach(0..<2, id: \.self) { side in
                    if let arm = model.recipe.piece(.arm, side: side) {
                        StackedRow(label: side == 0 ? "Left arm thickness" : "Right arm thickness",
                                   caption: "\(Int((arm.scale * Double(model.image(arm)?.height ?? 90)).rounded())) px") {
                            VineSlider("Thickness", value: arm.scale, range: 0.2...3) { v in model.drag(arm.id) { $0.scale = v } }
                                .frame(height: 28)
                        }
                    }
                }
                Text("Draw arms straight, shoulder on the left. They bend along his bones as he moves.")
                    .font(Jungle.small).foregroundColor(Jungle.faded).fixedSize(horizontal: false, vertical: true)
            } else {
                colour("Arm colour", \.armFill)
                colour("Outline", \.armInk)
                colour("Hair mark", \.armMark)
            }
            Text("Eyelids").font(Jungle.label).foregroundColor(Jungle.ink).padding(.top, 4)
            Chips(options: [("From his forehead", "auto"), ("Pick a colour", "pick")], selected: model.recipe.lidColor == nil ? "auto" : "pick") { v in
                model.edit { $0.lidColor = v == "auto" ? nil : ($0.lidColor ?? "#a05433") }
            }
            if model.recipe.lidColor != nil { colourOptional("Eyelid colour") }
            InlineRow(label: "Mouth opens", caption: "when he says oooo") {
                LeafSwitch(isOn: Binding(get: { model.recipe.mouthOn }, set: { on in model.edit { $0.mouthOn = on } }), label: "Mouth opens")
            }
        }
    }

    private func colour(_ name: String, _ key: WritableKeyPath<SkinRecipe, String>) -> some View {
        ColorPicker(selection: Binding(get: { Color(cgColor: Hex.color(model.recipe[keyPath: key]) ?? .black) },
                                       set: { c in model.edit { $0[keyPath: key] = Hex.string(NSColor(c).cgColor) } }),
                    supportsOpacity: false) {
            Text(name).font(Jungle.chip).foregroundColor(Jungle.ink)
        }
    }

    private func colourOptional(_ name: String) -> some View {
        ColorPicker(selection: Binding(get: { Color(cgColor: Hex.color(model.recipe.lidColor) ?? .black) },
                                       set: { c in model.edit { $0.lidColor = Hex.string(NSColor(c).cgColor) } }),
                    supportsOpacity: false) {
            Text(name).font(Jungle.chip).foregroundColor(Jungle.ink)
        }
    }
}

// MARK: Canvas

// The big picture of Onkey in sprite pixels, where pieces are dragged, resized and turned.
struct BuilderCanvas: View {
    @ObservedObject var model: BuilderModel
    @State private var grab: Grab?

    private enum Mode { case move, scale, turn }
    private struct Grab { let id: UUID; let mode: Mode; let start: CGPoint; let piece: SkinPiece }

    var body: some View {
        GeometryReader { geo in
            let k = geo.size.width / SkinRecipe.size.width
            Canvas { ctx, _ in
                ctx.scaleBy(x: k, y: k)
                draw(&ctx, k: k)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in dragged(g, k: k) }
                .onEnded { _ in
                    grab = nil
                    model.endDrag()
                })
        }
    }

    // MARK: Drawing

    private func draw(_ ctx: inout GraphicsContext, k: CGFloat) {
        let r = model.recipe
        let paper = CGRect(origin: .zero, size: SkinRecipe.size)
        ctx.fill(Path(paper), with: .color(Color(red: 1, green: 0.98, blue: 0.94)))
        var grid = Path()
        for x in stride(from: 0.0, through: paper.width, by: 60) { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: paper.height)) }
        for y in stride(from: 0.0, through: paper.height, by: 60) { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: paper.width, y: y)) }
        ctx.stroke(grid, with: .color(Jungle.faded.opacity(0.12)), lineWidth: 2)
        // His arms, at rest, behind everything.
        for (side, spec) in ArmSpec.both.enumerated() {
            if r.pictureArms, let arm = r.piece(.arm, side: side), let image = model.image(arm) {
                var c = ctx
                let thick = CGFloat(image.height) * arm.scale, length = CGFloat(spec.length) + 12
                c.translateBy(x: spec.root.x, y: spec.root.y)
                c.scaleBy(x: spec.out < 0 ? -1 : 1, y: arm.flip ? -1 : 1)
                c.draw(Image(decorative: image, scale: 1), in: CGRect(x: 0, y: -thick / 2, width: length, height: thick))
            } else {
                let shape = ArmGeometry.shape(spec, root: spec.root, pose: .rest(spec), seed: 0, boil: 0)
                var fill = Path(); fill.addLines(shape.fill); fill.closeSubpath()
                ctx.fill(fill, with: .color(Color(cgColor: Hex.color(r.armFill) ?? ArmLook().fill)))
                var ink = Path()
                for line in shape.ink { ink.addLines(line); ink.closeSubpath() }
                ctx.fill(ink, with: .color(Color(cgColor: Hex.color(r.armInk) ?? ArmLook().ink)))
                var mark = Path(); mark.move(to: shape.markFrom); mark.addLine(to: shape.markTo)
                ctx.stroke(mark, with: .color(Color(cgColor: Hex.color(r.armMark) ?? ArmLook().mark)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            }
        }
        for p in r.drawingOrder {
            guard let image = model.image(p) else { continue }
            var c = ctx
            if p.kind == .hand { c.clip(to: Path(SkinRecipe.handKeep(p.side))) }
            let size = SkinRecipe.footprint(of: p, image)
            c.translateBy(x: p.x, y: p.y)
            c.rotate(by: .radians(p.angle))
            c.scaleBy(x: p.flip ? -1 : 1, y: 1)
            c.draw(Image(decorative: image, scale: 1), in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        }
        if model.guides { drawGuides(&ctx) }
        // Where the pupils are looked for, and where the mouth opens.
        for eye in r.eyes(images: model.images) {
            let c = CGPoint(x: eye.x, y: eye.y)
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - eye.radius, y: c.y - eye.radius, width: eye.radius * 2, height: eye.radius * 2)),
                       with: .color(Color.blue.opacity(0.6)), style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
            var plus = Path()
            plus.move(to: CGPoint(x: c.x - 14, y: c.y)); plus.addLine(to: CGPoint(x: c.x + 14, y: c.y))
            plus.move(to: CGPoint(x: c.x, y: c.y - 14)); plus.addLine(to: CGPoint(x: c.x, y: c.y + 14))
            ctx.stroke(plus, with: .color(Color.blue.opacity(0.8)), lineWidth: 3)
        }
        if let m = r.piece(.mouth) {
            var c = ctx
            c.translateBy(x: m.x, y: m.y)
            c.rotate(by: .radians(m.angle))
            let w = 120 * m.scale
            var seam = Path()
            seam.move(to: CGPoint(x: -w / 2, y: 0)); seam.addQuadCurve(to: CGPoint(x: w / 2, y: 0), control: CGPoint(x: 0, y: 10))
            c.stroke(seam, with: .color(r.mouthOn ? Jungle.berry : Jungle.faded), style: StrokeStyle(lineWidth: 5, dash: [12, 8]))
        }
        if let p = model.selectedPiece, p.kind != .arm { drawSelection(&ctx, p, k: k) }
    }

    private func drawGuides(_ ctx: inout GraphicsContext) {
        let green = Color(red: 0.18, green: 0.6, blue: 0.29), purple = Color(red: 0.54, green: 0.29, blue: 0.75)
        let dash = StrokeStyle(lineWidth: 3, dash: [18, 12])
        ctx.fill(Path(CGRect(x: 262, y: 600, width: 118, height: 103)), with: .color(Jungle.berry.opacity(0.12)))
        ctx.fill(Path(CGRect(x: 1394, y: 600, width: 124, height: 113)), with: .color(Jungle.berry.opacity(0.12)))
        var line = Path()
        line.move(to: CGPoint(x: 0, y: 703)); line.addLine(to: CGPoint(x: 1774, y: 703))
        ctx.stroke(line, with: .color(green), style: dash)
        for spec in ArmSpec.both {
            ctx.stroke(Path(spec.handBox.insetBy(dx: 1.5, dy: 1.5)), with: .color(purple), lineWidth: 3)
            var wrist = Path()
            wrist.move(to: CGPoint(x: spec.wrist.x, y: spec.handBox.minY)); wrist.addLine(to: CGPoint(x: spec.wrist.x, y: spec.handBox.maxY))
            ctx.stroke(wrist, with: .color(purple), style: StrokeStyle(lineWidth: 3, dash: [12, 10]))
        }
        for (x0, x1) in [(620.0, 680.0), (1095.0, 1150.0)] {
            ctx.stroke(Path(CGRect(x: x0, y: 780, width: x1 - x0, height: 50)), with: .color(Jungle.berry), lineWidth: 3)
        }
        ctx.draw(Text("cut off").font(Jungle.hand(26)).foregroundColor(Jungle.berry), at: CGPoint(x: 321, y: 650))
        ctx.draw(Text("cut off").font(Jungle.hand(26)).foregroundColor(Jungle.berry), at: CGPoint(x: 1456, y: 655))
        ctx.draw(Text("hand").font(Jungle.hand(26)).foregroundColor(purple), at: CGPoint(x: 120, y: 580))
        ctx.draw(Text("hand").font(Jungle.hand(26)).foregroundColor(purple), at: CGPoint(x: 1650, y: 580))
    }

    private func corners(_ p: SkinPiece) -> [CGPoint] {
        let s = SkinRecipe.footprint(of: p, model.image(p))
        let signs: [(CGFloat, CGFloat)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        return signs.map { world(p, CGPoint(x: $0.0 * s.width / 2, y: $0.1 * s.height / 2)) }
    }

    private func handles(_ p: SkinPiece, k: CGFloat) -> (scale: CGPoint, turn: CGPoint) {
        let s = SkinRecipe.footprint(of: p, model.image(p))
        return (world(p, CGPoint(x: s.width / 2, y: s.height / 2)), world(p, CGPoint(x: 0, y: -s.height / 2 - 30 / k)))
    }

    private func drawSelection(_ ctx: inout GraphicsContext, _ p: SkinPiece, k: CGFloat) {
        let c = corners(p)
        var box = Path()
        box.addLines(c + [c[0]])
        ctx.stroke(box, with: .color(Jungle.ink), style: StrokeStyle(lineWidth: 1.5 / k, dash: [8 / k, 6 / k]))
        let h = handles(p, k: k), top = world(p, CGPoint(x: 0, y: -SkinRecipe.footprint(of: p, model.image(p)).height / 2))
        var stem = Path(); stem.move(to: top); stem.addLine(to: h.turn)
        ctx.stroke(stem, with: .color(Jungle.ink), lineWidth: 1.5 / k)
        for (q, color) in [(h.scale, Jungle.banana), (h.turn, Jungle.leaf)] {
            let r = 8 / k
            let dot = Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r))
            ctx.fill(dot, with: .color(color))
            ctx.stroke(dot, with: .color(Jungle.ink), lineWidth: 2 / k)
        }
    }

    // MARK: Dragging

    private func world(_ p: SkinPiece, _ local: CGPoint) -> CGPoint {
        let c = cos(p.angle), s = sin(p.angle), lx = Double(local.x), ly = Double(local.y)
        return CGPoint(x: p.x + lx * c - ly * s, y: p.y + lx * s + ly * c)
    }

    private func local(_ p: SkinPiece, _ q: CGPoint) -> CGPoint {
        let dx = Double(q.x) - p.x, dy = Double(q.y) - p.y, c = cos(-p.angle), s = sin(-p.angle)
        return CGPoint(x: dx * c - dy * s, y: dx * s + dy * c)
    }

    private func contains(_ p: SkinPiece, _ q: CGPoint) -> Bool {
        let l = local(p, q), s = SkinRecipe.footprint(of: p, model.image(p))
        return abs(l.x) <= s.width / 2 && abs(l.y) <= s.height / 2
    }

    // The piece under a point: the mouth and whatever's drawn on top first, then his arms, then
    // his body and what's behind it.
    private func hit(_ q: CGPoint) -> SkinPiece? {
        let r = model.recipe
        if let m = r.piece(.mouth), contains(m, q) { return m }
        let order = Array(r.drawingOrder.reversed())
        let behind: (SkinPiece) -> Bool = { $0.kind == .body || ($0.kind == .extra && !$0.front) }
        if let p = order.first(where: { !behind($0) && model.image($0) != nil && contains($0, q) }) { return p }
        for (side, spec) in ArmSpec.both.enumerated() {
            let lo = min(spec.root.x, spec.wrist.x), hi = max(spec.root.x, spec.wrist.x)
            if q.x >= lo && q.x <= hi && abs(q.y - spec.root.y) < 45, let arm = r.piece(.arm, side: side) { return arm }
        }
        if let p = order.first(where: { behind($0) && contains($0, q) }) { return p }
        // An eye drawn on the body can still be picked at its +.
        return r.pieces.first { $0.kind == .eye && hypot(Double(q.x) - $0.x, Double(q.y) - $0.y) < 40 }
    }

    private func dragged(_ g: DragGesture.Value, k: CGFloat) {
        let at = CGPoint(x: g.location.x / k, y: g.location.y / k)
        if grab == nil {
            let start = CGPoint(x: g.startLocation.x / k, y: g.startLocation.y / k)
            let reach = 14 / k
            if let p = model.selectedPiece, p.kind != .arm {
                let h = handles(p, k: k)
                if hypot(start.x - h.scale.x, start.y - h.scale.y) < reach { grab = Grab(id: p.id, mode: .scale, start: start, piece: p) }
                else if hypot(start.x - h.turn.x, start.y - h.turn.y) < reach { grab = Grab(id: p.id, mode: .turn, start: start, piece: p) }
            }
            if grab == nil {
                guard let p = hit(start) else { model.selected = nil; return }
                model.selected = p.id
                if p.kind == .arm { return }
                grab = Grab(id: p.id, mode: .move, start: start, piece: p)
            }
            model.beginDrag()
        }
        guard let grab else { return }
        let p0 = grab.piece
        let ax = Double(at.x), ay = Double(at.y), sx = Double(grab.start.x), sy = Double(grab.start.y)
        model.drag(grab.id) { p in
            switch grab.mode {
            case .move:
                p.x = (p0.x + ax - sx).rounded()
                p.y = (p0.y + ay - sy).rounded()
            case .scale:
                let d0 = max(1, hypot(sx - p0.x, sy - p0.y))
                p.scale = max(0.05, min(8, p0.scale * hypot(ax - p0.x, ay - p0.y) / d0))
            case .turn:
                var a = p0.angle + atan2(ay - p0.y, ax - p0.x) - atan2(sy - p0.y, sx - p0.x)
                let snap = (a / (.pi / 12)).rounded() * .pi / 12
                if abs(a - snap) < 0.05 { a = snap }   // Clicks to every 15°.
                p.angle = a
            }
        }
    }
}

// MARK: Live preview

struct PreviewHost: NSViewRepresentable {
    @ObservedObject var model: BuilderModel

    func makeNSView(context: Context) -> PreviewStage { PreviewStage(app: model.app) }

    func updateNSView(_ stage: PreviewStage, context: Context) {
        stage.mouthOn = model.recipe.mouthOn
        if stage.renderer !== model.preview { stage.setRenderer(model.preview) }
        stage.mode = model.mode
        if model.playing != stage.playing {
            stage.playing = model.playing
            if !model.playing { stage.seek(model.scrub * PreviewStage.loop) }
        } else if !model.playing && abs(stage.time - model.scrub * PreviewStage.loop) > 1e-6 {
            stage.seek(model.scrub * PreviewStage.loop)
        }
        if model.talks != stage.talks { stage.talks = model.talks; stage.talk() }
    }
}

// Onkey drawn exactly as he is on the desktop (the same PetView and arm rig), moving on his own.
final class PreviewStage: NSView {
    static let loop = 4.0            // Seconds the scrub slider spans.
    private static let zoom: CGFloat = 1.9   // Points per canvas point.
    unowned let app: OnkeyApp
    private let pet: PetView
    private(set) var renderer: OnkeyRenderer?
    private var rig = ArmRig()
    private var timer: Timer?
    private var last = 0.0
    private var origin = CGPoint.zero
    private var gaze: [CGPoint] = [.zero, .zero]
    private var blinkAt = 1.0, talkAt = -100.0
    private var sound: NSSound?
    var mode = PreviewMode.walk { didSet { if mode != oldValue { seek(0); if !playing { draw() } } } }
    var playing = true
    var mouthOn = true
    var talks = 0
    private(set) var time = 0.0

    init(app: OnkeyApp) {
        self.app = app
        let size = OnkeyRenderer.canvas
        pet = PetView(frame: NSRect(x: 0, y: 0, width: size.width * Self.zoom, height: size.height * Self.zoom))
        super.init(frame: NSRect(x: 0, y: 0, width: 340, height: 300))
        wantsLayer = true
        addSubview(pet)
        sound = app.baseSound?.copy() as? NSSound
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let s = pet.frame.size
        pet.setFrameOrigin(NSPoint(x: ((bounds.width - s.width) / 2).rounded(), y: ((bounds.height - s.height) / 2).rounded()))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        last = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if let renderer { setRenderer(renderer) }
    }

    func setRenderer(_ r: OnkeyRenderer?) {
        renderer = r
        guard let r else { return }
        let z = Self.zoom, pixels = z * (window?.backingScaleFactor ?? 2)
        guard let body = r.renderBody(pixelsPerPoint: pixels, blankEyes: true), let still = r.render(pixelsPerPoint: pixels) else { return }
        pet.show(body.image, scale: pixels / z)
        pet.setBase((OnkeyRenderer.canvas.height - still.opaqueBounds.maxY) * z)
        draw()
    }

    func talk() {
        talkAt = ProcessInfo.processInfo.systemUptime
        if mouthOn { sound?.stop(); sound?.play() }
    }

    // Starts the motion again from standing still and runs it to t seconds, so scrubbing shows
    // exactly what playing does.
    func seek(_ t: Double) {
        rig = ArmRig()
        origin = .zero
        time = 0
        let dt = 1.0 / 60
        for _ in 0..<Int(t / dt) { simulate(dt) }
        draw()
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.05, now - last)
        last = now
        if playing { simulate(dt) }
        draw()
    }

    private func simulate(_ dt: Double) {
        time += dt
        let walk = 532.0, climb = 370.0   // Sprite pixels a second, as on the desktop at the usual speed.
        switch mode {
        case .rest: break
        case .walk:
            let v = walk * rig.pace(dt: dt, remaining: 1e6, speed: walk) * dt
            rig.walked(dx: -v, dy: 0, distance: v)
        case .climb:
            let v = climb * rig.pace(dt: dt, remaining: 1e6, speed: climb) * dt
            rig.walked(dx: 0, dy: -v, distance: v)
        case .carried:
            // Swung about by an invisible hand.
            origin = CGPoint(x: 320 * sin(time * 2.3), y: -90 * sin(time * 3.1) - 60)
        }
        _ = rig.update(dt: dt, origin: origin, carried: mode == .carried, floppy: true, sketchy: false, lively: true)
    }

    private func draw() {
        guard let r = renderer else { return }
        let z = Self.zoom, canvas = OnkeyRenderer.canvas
        let bounce = CGFloat(rig.bounce)
        pet.setBodyLift(bounce * z)
        let pivot = OnkeyRenderer.canvasPoint(ArmRig.pivot, bounce: bounce)
        pet.setLean(rig.lean, stretch: rig.stretch, pivot: CGPoint(x: pivot.x * z, y: (canvas.height - pivot.y) * z))
        let k = z * CGFloat(OnkeyRenderer.spriteScale)
        pet.showArms(rig.shapes(sketchy: false), centerlines: rig.centerlines(), look: r.armLook, poses: rig.poses, hands: r.hands,
                     smooth: true, map: OnkeyRenderer.spriteToView(size: z), pointsPerPixel: k, contentsScale: 1 / k)
        func view(_ p: CGPoint) -> CGPoint {
            let c = OnkeyRenderer.canvasPoint(p, bounce: bounce)
            return CGPoint(x: c.x * z, y: (canvas.height - c.y) * z)
        }
        // His eyes follow the mouse.
        let mouse = window.map { pet.convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero
        var centers: [CGPoint] = []
        for (i, pupil) in r.pupils.enumerated() where i < 2 {
            let here = view(pupil.center)
            let dx = mouse.x - here.x, dy = mouse.y - here.y, d = hypot(dx, dy)
            let reach = OnkeyRenderer.pupilTravel * min(1, d / (25 * z))
            let target = d < 0.5 ? CGPoint.zero : CGPoint(x: dx / d * reach, y: -dy / d * reach)
            gaze[i].x += (target.x - gaze[i].x) * 0.2
            gaze[i].y += (target.y - gaze[i].y) * 0.2
            centers.append(view(CGPoint(x: pupil.center.x + gaze[i].x, y: pupil.center.y + gaze[i].y)))
        }
        pet.showPupils(r.pupils, at: centers, pointsPerPixel: k, contentsScale: 1 / k)
        // A blink every few seconds.
        let now = ProcessInfo.processInfo.systemUptime
        if now > blinkAt + 0.6 { blinkAt = now + 2.5 + Double.random(in: 0...2.5) }
        var closure: [CGFloat] = [], frames: [CGRect] = []
        for (i, interior) in r.eyeInteriors.enumerated() {
            let t = now - blinkAt - [0, 0.14][min(i, 1)]
            let c: Double = t < 0 ? 0 : t < 0.11 ? t / 0.11 : t < 0.21 ? 1 : t < 0.37 ? 1 - (t - 0.21) / 0.16 : 0
            closure.append(CGFloat(c))
            let rect = interior.rect, tl = OnkeyRenderer.canvasPoint(CGPoint(x: rect.minX, y: rect.minY), bounce: bounce)
            frames.append(CGRect(x: tl.x * z, y: (canvas.height - tl.y) * z - rect.height * k, width: rect.width * k, height: rect.height * k))
        }
        pet.showLids(r.eyeInteriors, frames: frames, closure: closure, color: r.lidColor, pointsPerPixel: k)
        // His mouth, following the loudness of his sound.
        let envelope = app.soundEnvelope, t = now - talkAt
        var open = 0.0
        if mouthOn && t >= 0 {
            if !envelope.isEmpty { if t < Double(envelope.count) / 60 { open = min(1, envelope[Int(t * 60)] * 1.25) } }
            else if t < 1.2 { open = sin(t / 1.2 * .pi) * 0.8 }
        }
        let o = OnkeyRenderer.canvasPoint(.zero, bounce: bounce), s0 = CGFloat(OnkeyRenderer.spriteScale)
        let map = CGAffineTransform(a: s0 * z, b: 0, c: 0, d: -s0 * z, tx: o.x * z, ty: (canvas.height - o.y) * z)
        pet.showMouth(open: CGFloat(open), spriteToView: map, place: r.mouth)
    }
}
