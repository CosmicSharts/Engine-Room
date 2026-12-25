//  Wall.swift
//  What everything stands on: sheet steel with a powder coat, and the light of the room falling across it. The coat was modelled
//  and path-traced like the other parts and repeats without a seam. The fall of light is worked out for the window as it is now.

import AppKit

final class Wall: Board {
    private enum Part: Int { case coat, proud, lip }
    static var ready: Bool { Art.has("wall") }

    /// How wide the raised plate at the left is, if there is one.
    var side: CGFloat = 0 { didSet { if side != oldValue { needsLayout = true; needsDisplay = true } } }
    /// A plate of its own whose left edge can be seen, like the inspector.
    var raised = false
    private let slate = Slate(), coat = CALayer(), edge = CALayer()
    private var tiles: [CALayer] = [], dressed: Palette?, shown = false, lit: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame); layerContentsPlacement = .scaleAxesIndependently      // while the window is being resized the light stretches along
        coat.masksToBounds = true; layer?.addSublayer(coat); layer?.addSublayer(edge)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func restyle() { dressed = nil }
    override func dropPicture() { cut = nil; slate.drop(layer); tiles.forEach { $0.contents = nil }; edge.contents = nil; dressed = nil; shown = false; Wall.piece = nil }
    override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); needsDisplay = true }

    private static let side: CGFloat = 256
    override func layout() {
        super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        let t = Wall.side, across = Int(ceil(bounds.width / t)), down = Int(ceil(bounds.height / t)), n = across * down; coat.frame = bounds
        while tiles.count > n { tiles.removeLast().removeFromSuperlayer() }
        while tiles.count < n { let l = CALayer(); l.contentsScale = 2; l.contents = tiles.first?.contents; coat.addSublayer(l); tiles.append(l) }
        for (i, l) in tiles.enumerated() { l.frame = CGRect(x: CGFloat(i % max(across, 1)) * t, y: CGFloat(i / max(across, 1)) * t, width: t, height: t) }
        // The light stretches while somebody pulls at the window, but the plate at the left stays as wide as it is.
        let still = CGRect(x: 0, y: 0, width: 1, height: 1), part = Slate.hurry && side > 0 && lit > side + 8 ? CGRect(x: (side + 2) / lit, y: 0, width: 1 - (side + 2) / lit, height: 1) : still; if layer?.contentsCenter != part { layer?.contentsCenter = part }
        edge.isHidden = side == 0 && !raised; edge.frame = CGRect(x: side - 60, y: 0, width: 120, height: bounds.height)
    }
    override func updateLayer() {
        guard Wall.ready else { slate.drop(layer); layer?.backgroundColor = P.ground; coat.isHidden = true; edge.isHidden = true; return }
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        if dressed !== P {
            dressed = P; coat.isHidden = false; let p = Wall.picture(); tiles.forEach { $0.contents = p }
            edge.contents = side > 0 || raised ? Art.image("wall", (raised ? Part.lip : .proud).rawValue) : nil; shown = false
        }
        if inLiveResize && shown || isHiddenOrHasHiddenAncestor { return }; shown = true; lit = bounds.width; layer?.contentsCenter = CGRect(x: 0, y: 0, width: 1, height: 1)
        slate.show(in: layer, bounds.size, scale: 1) { Wall.shine($0, at: self.place, of: self.whole, side: self.side); return true }
    }
    private var whole: CGSize { superview?.bounds.size ?? bounds.size }
    private var place: CGPoint { superview == nil ? .zero : frame.origin }

    // A view that has to hide what passes beneath it, such as the headings of a table, draws the piece of wall behind it itself.
    private var cut: (at: CGRect, of: CGSize, look: Palette, scale: CGFloat, image: CGImage)?
    static func draw(_ c: CGContext, behind v: NSView) {
        var a = v
        while let p = a.superview {
            if let i = p.subviews.firstIndex(of: a), let w = p.subviews[..<i].last(where: { ($0 as? Wall)?.isHidden == false }) as? Wall, let m = w.piece(v.convert(v.bounds, to: w), abs(c.ctm.a)) { let was = c.interpolationQuality, s = abs(c.ctm.a); c.interpolationQuality = .none; c.image(m, in: CGRect(x: 0, y: 0, width: CGFloat(m.width) / s, height: CGFloat(m.height) / s)); c.interpolationQuality = was; return }
            a = p
        }
        c.fill(v.bounds, P.ground)
    }
    private func piece(_ r: CGRect, _ s: CGFloat) -> CGImage? {
        if let k = cut, k.look === P, k.scale == s, k.at == r && k.of == whole || Slate.hurry && k.at.origin == r.origin && k.at.height == r.height && k.at.width >= r.width { return k.image }
        var r = r; if Slate.hurry { r.size.width = ((r.width + 160) / 64).rounded(.down) * 64 }; let W = Int((r.width * s).rounded()), H = Int((r.height * s).rounded())
        func sheet(_ w: Int, _ h: Int) -> CGContext? { CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) }
        guard W > 0, H > 0, let l = sheet(Int(r.width.rounded(.up)), Int(r.height.rounded(.up))), let o = sheet(W, H), let t = Art.image("wall", Part.coat.rawValue) else { return nil }
        Wall.shine(l, at: CGPoint(x: place.x + r.minX, y: place.y + r.minY), of: whole, side: side - r.minX); guard let light = l.makeImage() else { return nil }
        o.translateBy(x: 0, y: CGFloat(H)); o.scaleBy(x: s, y: -s); o.interpolationQuality = .low; o.image(light, in: CGRect(x: 0, y: 0, width: CGFloat(l.width), height: CGFloat(l.height))); if s == 2 { o.interpolationQuality = .none }
        let q = Wall.side; for j in Int(floor(r.minY / q))...Int(floor((r.maxY - 0.01) / q)) { for i in Int(floor(r.minX / q))...Int(floor((r.maxX - 0.01) / q)) { o.image(t, in: CGRect(x: CGFloat(i) * q - r.minX, y: CGFloat(j) * q - r.minY, width: q, height: q)) } }
        guard let m = o.makeImage() else { return nil }; cut = (r, whole, P, s, m); return m
    }

    /// One piece of the coat, shared by every wall on screen.
    private static var piece: (Palette, Any)?
    private static func picture() -> Any? {
        if let p = piece, p.0 === P { return p.1 }; guard let i = Art.image("wall", Part.coat.rawValue) else { return nil }
        let q: Any = Slate.memory(i) ?? i; piece = (P, q); return q
    }

    // MARK: Light

    /// What falls on a spot of the window, both counted from 0 to 1 from the top left: how much light, and how much of it the satin coat throws straight back.
    private static func light(_ u: Float, _ v: Float) -> (Float, Float) {
        let x = u * 1.55, y = v, lamp = P.dark ? SIMD3<Float>(0.42, -0.35, 0.55) : SIMD3<Float>(0.25, -0.55, 1.10), mid = SIMD2<Float>(0.62, 0.34)
        func fall(_ x: Float, _ y: Float) -> Float { let dx = x - lamp.x, dy = y - lamp.y, d = dx * dx + dy * dy + lamp.z * lamp.z; return lamp.z * lamp.z / (d * d) }
        let e = fall(x, y) / fall(mid.x, mid.y), dx = x - lamp.x, dy = y - lamp.y
        return P.dark ? (1 + 0.72 * (pow(e, 0.34) - 1), exp(-(dx * dx + dy * dy) / 0.40)) : (1 + 0.20 * (pow(e, 0.25) - 1), 0)
    }
    private static func levels(_ c: CGColor) -> SIMD3<Float> { let k = c.components ?? [0, 0, 0]; return SIMD3(Float(k[0]), Float(k[1]), Float(k[2])) * 255 }
    /// The colour of the wall with the light on it, point by point. Each value is rounded by chance in proportion, so that a slow fall of light shows no bands.
    private static func shine(_ c: CGContext, at: CGPoint, of whole: CGSize, side: CGFloat) {
        guard let d = c.data else { return }; let w = c.width, h = c.height
        let step = 16, nx = w / step + 2, ny = h / step + 2, warm: SIMD3<Float> = P.dark ? [0.16, 0.02, -0.14] : [0.05, 0.0, -0.07], glow: SIMD3<Float> = [7, 4.6, 2.4]
        let falls = (0..<nx * ny).map { k in Wall.light(Float((at.x + CGFloat(k % nx * step)) / max(whole.width, 1)), Float((at.y + CGFloat(k / nx * step)) / max(whole.height, 1))) }
        func net(_ color: CGColor) -> [SIMD3<Float>] { let g = Wall.levels(color); return falls.map { l, s in g * l * (SIMD3(repeating: 1) + warm * (l - 1)) + glow * s } }
        let runs = side > 0 ? [(0, min(Int(side), w), net(P.sidebar)), (min(Int(side), w), w, net(P.ground))] : [(0, w, net(P.ground))]; var seed: UInt32 = 0x9E37_79B9
        for (from, to, n) in runs { n.withUnsafeBufferPointer { n in
            for y in 0..<h {
                let p = d.advanced(by: y * c.bytesPerRow).assumingMemoryBound(to: UInt8.self), j = y / step, t = Float(y % step) / Float(step); var x = from
                while x < to {
                    let i = x / step, end = min((i + 1) * step, to), a = n[j * nx + i] + (n[(j + 1) * nx + i] - n[j * nx + i]) * t, b = n[j * nx + i + 1] + (n[(j + 1) * nx + i + 1] - n[j * nx + i + 1]) * t, more = (b - a) / Float(step); var q = a + more * Float(x % step)
                    while x < end {
                        seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; let r = Float(seed >> 8) / 16_777_216, o = x &* 4
                        p[o] = UInt8(min(q.z + r, 255)); p[o + 1] = UInt8(min(q.y + r, 255)); p[o + 2] = UInt8(min(q.x + r, 255)); p[o + 3] = 255; q += more; x += 1
                    }
                }
            }
        } }
    }
}

/// A view of its own standing on a wall, for the smaller windows.
final class OnWall: Board {
    private let wall = Wall(), top: Board
    override var isHolder: Bool { true }
    init(_ b: Board, radius: CGFloat = 0) {
        top = b; super.init(frame: b.frame); add(wall, b)
        if radius > 0 { layer?.cornerRadius = radius; layer?.masksToBounds = true; layer?.borderWidth = 0.5; layer?.borderColor = P.rule }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); wall.frame = bounds; top.frame = bounds }
    override func restyle() { if layer?.borderWidth ?? 0 > 0 { layer?.borderColor = P.rule } }
    override var mouseDownCanMoveWindow: Bool { top.mouseDownCanMoveWindow }
}
