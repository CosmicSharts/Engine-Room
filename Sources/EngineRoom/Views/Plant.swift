//  Plant.swift
//  The photo-real parts of the plant: gauge glasses, lamps, the battery jar, pipes, plates and fans.
//  Each was pictured once at a set size. Here it is cut so that ends and corners keep their shape while the middle stretches.

import AppKit

enum Plant {
    static let art = "plant"
    static var ready: Bool { Art.has(art) }
    enum Part: Int { case tube, level, lampOff, lampOn, jar, wired, apps, compressed, cached, pipe, slugMemory, slugDisk, slugNetwork, sight, sightLevel, plate, fan, rotor, cap, seam }
    private static func shape(_ p: Part) -> Art.Shape {
        switch p {
        case .tube: Art.Shape(0.44, 1.64, 0.149, 1.43, (0, 0.38, 0, 0.36))
        case .level: Art.Shape(0.44, 0.57, 0.44, 0.57, (0, 0.14, 0, 0))
        case .lampOff, .lampOn: Art.Shape(0.44, 0.44, 0.216, 0.216, (0, 0, 0, 0))
        case .jar, .wired, .apps, .compressed, .cached: Art.Shape(2.20, 2.50, 1.5, 1.9, (0.58, 0.90, 0.58, 0.55))
        case .pipe: Art.Shape(1.30, 0.36, 1.10, 0.164, (0.26, 0, 0.26, 0))
        case .slugMemory, .slugDisk, .slugNetwork: Art.Shape(0.26, 0.20, 0.146, 0.08, (0.11, 0, 0.11, 0))
        case .sight: Art.Shape(1.80, 0.36, 1.572, 0.168, (0.36, 0, 0.36, 0))
        case .sightLevel: Art.Shape(0.70, 0.36, 0.70, 0.36, (0, 0, 0.28, 0))
        case .plate: Art.Shape(2.10, 1.70, 1.60, 1.20, (0.55, 0.55, 0.55, 0.55))
        case .fan: Art.Shape(0.56, 0.56, 0.408, 0.408, (0, 0, 0, 0))
        case .rotor: Art.Shape(0.36, 0.36, 0.328, 0.328, (0, 0, 0, 0))
        case .cap, .seam: Art.Shape(2.20, 0.18, 1.5, 0.18, (0.58, 0, 0.58, 0))
        }
    }
    static func around(_ p: Part, _ r: CGRect, _ k: CGFloat = 1) -> CGRect { shape(p).around(r, k) }

    private static var made: [String: CGImage] = [:], raw: [Int: CGImage] = [:]
    static func forget() { made = [:]; raw = [:] }
    static var held: Int { (Array(made.values) + Array(raw.values)).reduce(0) { $0 + $1.bytesPerRow * $1.height } }
    /// The pictures as they came are large and only needed while others are made from them.
    static func close() { raw = [:] }
    private static var turn = 0
    /// Once the page that shows them has been left for a while they go. Until then coming back costs nothing.
    static func rest(after s: Double = 20) { turn += 1; let n = turn; DispatchQueue.main.asyncAfter(deadline: .now() + s) { if n == turn { forget() } } }
    static func wanted() { turn += 1 }

    /// A part whose picture is to cover `size` points, drawn for exactly those pixels.
    static func image(_ p: Part, _ size: CGSize, _ k: CGFloat = 1, scale: CGFloat) -> CGImage? {
        let key = "\(p.rawValue) \(Int((size.width * scale).rounded())) \(Int((size.height * scale).rounded())) \(Int(k * 1000)) \(P.dark)"; if let i = made[key] { return i }
        guard let src = raw[p.rawValue] ?? Art.image(art, p.rawValue) else { return nil }; raw[p.rawValue] = src
        let i = Art.stretch(src, shape(p), size, k, scale: scale); made[key] = i; return i
    }
    /// A part at its own size, and the middle of it that a layer may stretch, for while somebody pulls at the window.
    static func whole(_ p: Part, _ k: CGFloat, scale: CGFloat) -> CGImage? { let s = shape(p); return image(p, CGSize(width: s.w * 100 * k, height: s.h * 100 * k), k, scale: scale) }
    static func middle(_ p: Part, flipped: Bool) -> CGRect { let s = shape(p), e = s.keep; return CGRect(x: e.left / s.w, y: (flipped ? e.top : e.bottom) / s.h, width: 1 - (e.left + e.right) / s.w, height: 1 - (e.top + e.bottom) / s.h) }
    /// A part as memory that can be read row by row: what of it lies within `cut`, in points from its top left, and inside `outline`.
    static func sheet(_ p: Part, _ size: CGSize, cut: CGRect, outline: CGPath?, scale: CGFloat) -> CGContext? {
        guard let src = raw[p.rawValue] ?? Art.image(art, p.rawValue), let whole = Art.stretch(src, shape(p), size, 1, scale: scale) else { return nil }; raw[p.rawValue] = src
        let w = Int((cut.width * scale).rounded()), h = Int((cut.height * scale).rounded())
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        if let o = outline { var t = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: CGFloat(h)); if let q = o.copy(using: &t) { c.addPath(q); c.clip() } }
        c.interpolationQuality = .none; c.draw(whole, in: CGRect(x: -(cut.minX * scale).rounded(), y: CGFloat(h - whole.height) + (cut.minY * scale).rounded(), width: CGFloat(whole.width), height: CGFloat(whole.height))); return c
    }
    /// Draws a part into a picture of the whole, on whole pixels so that nothing is blurred.
    static func draw(_ c: CGContext, _ p: Part, _ r: CGRect, _ k: CGFloat = 1, scale: CGFloat) {
        let q = around(p, r, k), o = CGPoint(x: (q.minX * scale).rounded() / scale, y: (q.minY * scale).rounded() / scale)
        if let i = image(p, q.size, k, scale: scale) { c.image(i, in: CGRect(origin: o, size: CGSize(width: CGFloat(i.width) / scale, height: CGFloat(i.height) / scale))) }
    }
}
