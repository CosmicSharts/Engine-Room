//  Panel.swift
//  The panel everything is set into: windows that charts are seen through, slots for the small ones, enamel keys, and rails of
//  glass whose white filling is dyed in whatever colour is wanted.

import AppKit
import EngineC

enum Panel {
    static var ready: Bool { Art.has("panel") }
    enum Part: Int { case window, slot, key, pressed, rail, filling, vessel, wine, collar, tile, off, on }
    private static func shape(_ p: Part) -> Art.Shape {
        switch p {
        case .window: Art.Shape(2.20, 1.40, 1.80, 1.00, (0.36, 0.36, 0.36, 0.36))             // the part is the opening; the frame lies round it
        case .slot: Art.Shape(1.14, 0.74, 0.90, 0.50, (0.22, 0.22, 0.22, 0.22))
        case .key, .pressed: Art.Shape(1.50, 0.80, 1.20, 0.50, (0.27, 0.27, 0.27, 0.27))
        case .rail, .filling: Art.Shape(1.54, 0.26, 1.30, 0.09, (0.26, 0, 0.26, 0))
        case .vessel, .wine: Art.Shape(2.00, 0.60, 1.60, 0.29, (0.42, 0, 0.42, 0))
        case .collar: Art.Shape(0.24, 0.60, 0.028, 0.29)
        case .tile: Art.Shape(1.44, 1.04, 1.20, 0.80, (0.20, 0.20, 0.20, 0.20))
        case .off, .on: Art.Shape(0.36, 0.36, 0.15, 0.15)                                     // a tick box, 15 points square; its rim reaches half a point further
        }
    }
    /// How far the frame of a window reaches beyond its opening, in points.
    static let frame: CGFloat = 4.6

    // Pictures already cut to size, the latest last. A page has a handful; what has not been used for longest goes first.
    private static var made: [(key: String, image: CGImage, used: Double)] = []
    static func forget() { made = []; stamps = [:]; nines = [:] }
    static var held: Int { made.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height } }
    private static func keep(_ key: String, _ make: () -> CGImage?) -> CGImage? {
        let t = CACurrentMediaTime(); if let i = made.lastIndex(where: { $0.key == key }) { made[i].used = t; let e = made[i]; if i < made.count - 8 { made.remove(at: i); made.append(e) }; return e.image }
        guard let i = make() else { return nil }; made.append((key, i, t)); if made.count > 40 { made.removeFirst(10) }; if held > 5_000_000 { made.removeAll { t - $0.used > 12 } }; return i
    }
    /// While somebody pulls at the window every frame changes size at every step. Then it is put together on the spot from nine pieces of the
    /// picture at its own size, and nothing is kept. The middle is as good as plain, so one colour stands in for it.
    private static var nines: [String: (pieces: [CGImage], middle: CGColor, at: (l: CGFloat, t: CGFloat, r: CGFloat, b: CGFloat))] = [:]
    private static func lay(_ c: CGContext, _ p: Part, _ q: CGRect, _ s: CGFloat) -> Bool {
        let key = "\(p) \(s) \(P.dark)", sh = shape(p), k = sh.keep; guard k.left > 0, q.width > (k.left + k.right) * 100 + 2, k.top == 0 || q.height > (k.top + k.bottom) * 100 + 2 else { return false }
        if nines[key] == nil {
            guard let src = Art.image("panel", p.rawValue), let i = Art.stretch(src, sh, CGSize(width: sh.w * 100, height: sh.h * 100), 1, scale: s) else { return false }
            let W = i.width, H = i.height, l = Int((k.left * 100 * s).rounded()), t = Int((k.top * 100 * s).rounded()), r = Int((k.right * 100 * s).rounded()), b = Int((k.bottom * 100 * s).rounded()); var n: [CGImage] = []
            // Rails and vessels only grow longer, so for them it is an end, a slice of the middle, and the other end.
            for (y, h) in k.top == 0 ? [(0, H)] : [(0, t), (t, H - t - b), (H - b, b)] { for (x, w) in [(0, l), (l, W - l - r), (W - r, r)] { if let e = i.cropping(to: CGRect(x: x, y: y, width: w, height: h)) { n.append(e) } } }
            var v = [UInt8](repeating: 0, count: 4); if n.count == 3 { nines[key] = (n, P.well, (CGFloat(l) / s, 0, CGFloat(r) / s, 0)) }
            guard n.count == 9 || n.count == 3, let one = CGContext(data: &v, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            if n.count == 9 { one.interpolationQuality = .high; one.draw(n[4], in: CGRect(x: 0, y: 0, width: 1, height: 1)); let a = CGFloat(max(v[3], 1)); nines[key] = (n, CGColor(srgbRed: CGFloat(v[0]) / a, green: CGFloat(v[1]) / a, blue: CGFloat(v[2]) / a, alpha: a / 255), (CGFloat(l) / s, CGFloat(t) / s, CGFloat(r) / s, CGFloat(b) / s)) }
        }
        guard let n = nines[key] else { return false }; let was = c.interpolationQuality; c.interpolationQuality = .none; defer { c.interpolationQuality = was }
        func e(_ v: CGFloat) -> CGFloat { (v * s).rounded() / s }; let xs = [e(q.minX), e(q.minX) + n.at.l, e(q.maxX) - n.at.r, e(q.maxX)], ys = [e(q.minY), e(q.minY) + n.at.t, e(q.maxY) - n.at.b, e(q.maxY)]
        if n.pieces.count == 3 { for i in 0..<3 { c.image(n.pieces[i], in: CGRect(x: xs[i], y: ys[0], width: xs[i + 1] - xs[i], height: CGFloat(n.pieces[i].height) / s)) }; return true }
        for j in 0..<3 { for i in 0..<3 { let r = CGRect(x: xs[i], y: ys[j], width: xs[i + 1] - xs[i], height: ys[j + 1] - ys[j]); if i == 1 && j == 1 { c.fill(r, n.middle) } else { c.image(n.pieces[j * 3 + i], in: r) } } }
        return true
    }
    private static func image(_ p: Part, _ size: CGSize, _ scale: CGFloat) -> CGImage? {
        keep("\(p) \(Int((size.width * scale).rounded())) \(Int((size.height * scale).rounded())) \(P.dark)") { Art.image("panel", p.rawValue).flatMap { Art.stretch($0, shape(p), size, 1, scale: scale) } }
    }
    private static func put(_ c: CGContext, _ i: CGImage, at o: CGPoint, _ s: CGFloat) {
        let was = c.interpolationQuality; c.interpolationQuality = .none
        c.image(i, in: CGRect(x: (o.x * s).rounded() / s, y: (o.y * s).rounded() / s, width: CGFloat(i.width) / s, height: CGFloat(i.height) / s)); c.interpolationQuality = was
    }
    /// Draws a part so that it covers `r`; its shadow falls outside. False when there are no pictures.
    @discardableResult static func draw(_ c: CGContext, _ p: Part, _ r: CGRect) -> Bool {
        let s = abs(c.ctm.a), q = shape(p).around(r); guard ready, r.width > 1, r.height > 1 else { return false }; if Slate.hurry, lay(c, p, q, s) { return true }
        guard let i = image(p, q.size, s) else { return false }; put(c, i, at: q.origin, s); return true
    }

    /// A tick box, 15 points square: a small hollow, and the green tile that sits in it.
    static func tick(_ c: CGContext, _ b: CGRect, _ on: Bool, hover: Bool) {
        if draw(c, on ? .on : .off, b) { if hover { c.fill(b.insetBy(dx: 0.5, dy: 0.5), radius: 2.5, P.lift.alpha(on || P.dark ? 0.08 : 0.4)) }; return }
        c.fill(b, radius: 3, on ? P.selection : hover ? P.plateAlt : P.plate); if on { Glyph.draw(c, "checkmark", center: CGPoint(x: b.midX, y: b.midY), size: 9, P.selectionInk, .bold) } else { c.stroke(b, radius: 3, P.faint) }
    }

    /// The filling of a rail or a vessel in one colour, a pixel wide and as high as its picture: light where the glass is lit, deep at the edges.
    private static func dye(_ p: Part, _ color: CGColor, _ scale: CGFloat) -> CGImage? {
        let k = color.components ?? [0, 0, 0]
        return keep("\(p) \(scale) \(P.dark) \(k)") {
            let s = shape(p), h = Int((s.h * 100 * scale).rounded()); guard k.count >= 3, let src = Art.image("panel", p.rawValue)?.cropping(to: CGRect(x: 0, y: 0, width: 1e5, height: 1e5)) else { return nil }
            guard let slice = src.cropping(to: CGRect(x: src.width / 2 - 8, y: 0, width: 16, height: src.height)) else { return nil }
            var b = [UInt8](repeating: 0, count: h * 4); guard let c = CGContext(data: &b, width: 1, height: h, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.interpolationQuality = .high; c.draw(slice, in: CGRect(x: 0, y: 0, width: 1, height: h))
            let top = Int(((s.h / 2 - s.bh / 2) * 100 * scale).rounded()) + 1, low = h - top; func light(_ y: Int) -> CGFloat { (0.299 * CGFloat(b[y * 4]) + 0.587 * CGFloat(b[y * 4 + 1]) + 0.114 * CGFloat(b[y * 4 + 2])) / 255 }
            let g = P.ground.components ?? [0, 0, 0], under = 0.299 * g[0] + 0.587 * g[1] + 0.114 * g[2]; func shown(_ y: Int) -> CGFloat { light(y) + (1 - CGFloat(b[y * 4 + 3]) / 255) * under }
            let tone = (0..<h).map(shown), body = (top..<low).map { tone[$0] }.sorted(), mid = max(body.isEmpty ? 1 : body[body.count / 2], 0.02)
            for y in 0..<h {
                if y < top || y >= low { for j in 0..<4 { b[y * 4 + j] = 0 }; continue }
                // A rounded body of liquid, deeper towards its edges, with the glass in front of it catching a streak of light along its upper side
                let v = tone[y] / mid, edge: CGFloat = y == top || y == low - 1 ? 0.6 : 1, t = (CGFloat(y - top) + 0.5) / CGFloat(low - top), round = P.dark ? pow(max(0, 1 - pow(abs(2 * t - 1), 2.4)), 0.42) : 1, streak = (P.dark ? 0.36 : 0.30) * exp(-pow((t - 0.24) / 0.085, 2))
                for j in 0..<3 { var q = (v <= 1 ? k[j] * pow(v, 1.9) : k[j] + (1 - k[j]) * min(1, (v - 1) * 0.95)) * round; q += (1 - q) * streak; b[y * 4 + j] = UInt8(min(max(q, 0), 1) * edge * 255 + 0.5) }; b[y * 4 + 3] = UInt8(edge * 255)
            }
            return c.makeImage()
        }
    }
    /// Fills part of a rail or a vessel, from x0 to x1, with a rounded end where the liquid stops.
    private static func pour(_ c: CGContext, _ p: Part, _ r: CGRect, _ x0: CGFloat, _ x1: CGFloat, _ color: CGColor, round: CGFloat) {
        let s = abs(c.ctm.a), sh = shape(p); guard x1 - x0 > 0.4, let i = dye(p, color, s) else { return }; let h = sh.h * 100, y = ((r.midY - h / 2) * s).rounded() / s
        c.saveGState(); let box = CGRect(x: x0, y: y, width: x1 - x0, height: h)
        if round > 0 { let q = CGRect(x: x0 - 20, y: r.minY, width: x1 - x0 + 20, height: r.height); c.addPath(CGPath(roundedRect: q, cornerWidth: min(round, q.width / 2), cornerHeight: min(round, q.height / 2), transform: nil)); c.clip(); c.clip(to: CGRect(x: x0, y: y, width: x1 - x0 + 1, height: h)) }
        let was = c.interpolationQuality; c.interpolationQuality = .none; c.image(i, in: box); c.interpolationQuality = was; c.restoreGState()
    }
    /// What the frame does to the light inside it, laid over sheet and readings alike: a shadow along the top and the left side, and a little less light further down.
    static func shade(_ c: CGContext, _ r: CGRect, falling: Bool) {
        guard ready, let m = c.data, c.bitsPerPixel == 32 else { return }; let n = Int(6 * abs(c.ctm.a)), d = r.applying(c.ctm), top = c.height - Int(d.maxY.rounded()), high = d.height.rounded()
        let x0 = max(Int(d.minX.rounded()), 0), x1 = min(Int(d.maxX.rounded()), c.width), y0 = max(top, 0), y1 = min(c.height - Int(d.minY.rounded()), c.height); guard x1 > x0, y1 > y0 else { return }
        var keep = [UInt16](repeating: 256, count: y1 - y0), add = [UInt16](repeating: 0, count: y1 - y0); let deep: CGFloat = P.dark ? 0.5 : 0.17, edge = (0..<n).map { i in deep * pow(1 - (CGFloat(i) + 0.5) / CGFloat(n), 2) }
        for i in keep.indices {
            let y = i + y0 - top, l = falling ? Panel.fall((CGFloat(y) + 0.5) / high) : (0, 0), e = 1 - (y < n ? edge[y] : 0)
            keep[i] = UInt16(((1 - l.1) * e * 256).rounded()); add[i] = UInt16(min(l.0 * l.1 * e * 255 * 256, CGFloat(256 - keep[i]) * 255))
        }
        let p = m.advanced(by: y0 * c.bytesPerRow + x0 * 4).assumingMemoryBound(to: UInt8.self); er_shade_rows(p, c.bytesPerRow, x1 - x0, y1 - y0, keep, add)
        if d.minX.rounded() >= 0 { er_shade_side(p, c.bytesPerRow, min(n, x1 - x0), y1 - y0, edge.map { UInt16(((1 - $0 * 0.7) * 256).rounded()) }) }
    }
    /// How light falls off towards the bottom: a level of grey, and how much of it lies over what is there.
    static func fall(_ t: CGFloat) -> (CGFloat, CGFloat) { if P.dark { return (0, 0.34 * t * t) }; return t < 0.4 ? (1, 0.10 - 0.25 * t) : (0, 0.15 * t - 0.06) }
    // Glazed tiles: only their edges are pictures, so a page full of them costs next to nothing.
    private static let bevel: CGFloat = 8, out: CGFloat = 1                       // how much of the edge keeps its shape, and how far its shadow may reach
    private static var stamps: [String: [CGImage]] = [:]
    /// The eight pieces round the middle of a tile in one colour: corners from the top left, then top, bottom, left and right.
    private static func stamp(_ color: CGColor, _ scale: CGFloat) -> [CGImage]? {
        let k = color.components ?? [], key = "\(Int(k[0] * 255)) \(Int(k[1] * 255)) \(Int(k[2] * 255)) \(scale) \(P.dark)"; if let s = stamps[key] { return s }; if stamps.count > 120 { stamps = [:] }
        let s = shape(.tile), box = s.around(CGRect(x: 0, y: 0, width: bevel * 2 + 2, height: bevel * 2 + 2)); guard k.count >= 3, let src = Art.image("panel", Part.tile.rawValue), let i = Art.stretch(src, s, box.size, 1, scale: scale) else { return nil }
        let w = i.width, h = i.height; var b = [UInt8](repeating: 0, count: w * h * 4); guard let c = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        let depth = { (x: Int, n: Int) in (min(CGFloat(x), CGFloat(n - 1 - x)) + 0.5) / scale + box.minX }, last = Int(((bevel + out) * scale).rounded()) - 1 + Int((-box.minX - out) * scale + 0.5)
        var v = [CGFloat](repeating: 1, count: w * h)                                // how light each spot is beside the glaze itself; towards the middle it runs out into the plain colour
        for y in 0..<h { for x in 0..<w { let p = (y * w + x) * 4, a = CGFloat(b[p + 3]) / 255; if a < 0.01 { continue }; let t = clamp((min(depth(x, w), depth(y, h)) - 3.5) / (bevel - 4.5), 0, 1); v[y * w + x] = (0.299 * CGFloat(b[p]) + 0.587 * CGFloat(b[p + 1]) + 0.114 * CGFloat(b[p + 2])) / 128.4 / a * (1 - t) + t } }
        let was = v                                                                  // a reflection that reaches past a corner piece fades out before the plain edge begins
        for y in 0..<h { for x in 0..<w {
            let cx = x < w / 2 ? min(x, last) : max(x, w - 1 - last), cy = y < h / 2 ? min(y, last) : max(y, h - 1 - last), ux = clamp(depth(x, w) / (bevel - 0.25), 0, 1), uy = clamp(depth(y, h) / (bevel - 0.25), 0, 1), p = (y * w + x) * 4, a = CGFloat(b[p + 3]) / 255
            let end = x < w / 2 ? last : w - 1 - last, low = y < h / 2 ? last : h - 1 - last; var q = was[y * w + x]
            if cx == x { q -= ux * ux * (was[y * w + end] - was[y * w + w / 2]) }; if cy == y { q -= uy * uy * (was[low * w + x] - was[h / 2 * w + x]) }
            if a < 0.01 { continue }; let over = q - 1, lit = P.dark ? 0.8 * over / (over + 0.6) : min(1, over * 1.1)
            for j in 0..<3 { let z = q <= 1 ? k[j] * q : k[j] + (1 - k[j]) * lit; b[p + j] = UInt8(min(max(z, 0), 1) * a * 255 + 0.5) }
        } }
        guard let whole = c.makeImage() else { return nil }; let n = Int(((bevel + out) * scale).rounded()), x0 = Int((-box.minX - out) * scale + 0.5), y0 = Int((-box.minY - out) * scale + 0.5), full = Int((bevel * 2 + 2 + out * 2) * scale + 0.5), m = full / 2
        let cuts = [(0, 0, n, n), (full - n, 0, n, n), (0, full - n, n, n), (full - n, full - n, n, n), (m, 0, 1, n), (m, full - n, 1, n), (0, m, n, 1), (full - n, m, n, 1)]
        let pieces = cuts.compactMap { whole.cropping(to: CGRect(x: x0 + $0.0, y: y0 + $0.1, width: $0.2, height: $0.3)) }; if pieces.count == 8 { stamps[key] = pieces; return pieces }; return nil
    }
    static func tile(_ c: CGContext, _ r: CGRect, _ color: CGColor) -> Bool {
        let s = abs(c.ctm.a), n = bevel + out, x0 = (r.minX * s).rounded() / s, y0 = (r.minY * s).rounded() / s, x1 = (r.maxX * s).rounded() / s, y1 = (r.maxY * s).rounded() / s
        guard ready, x1 - x0 > bevel * 2 + 1, y1 - y0 > bevel * 2 + 1, let p = stamp(color, s) else { return false }
        let a = x0 - out, b = y0 - out, e = x1 + out - n, f = y1 + out - n, was = c.interpolationQuality; c.interpolationQuality = .none
        c.fill(CGRect(x: a + n, y: b + n, width: e - a - n, height: f - b - n), color)
        for (i, q) in [CGRect(x: a, y: b, width: n, height: n), CGRect(x: e, y: b, width: n, height: n), CGRect(x: a, y: f, width: n, height: n), CGRect(x: e, y: f, width: n, height: n),
                       CGRect(x: a + n, y: b, width: e - a - n, height: n), CGRect(x: a + n, y: f, width: e - a - n, height: n), CGRect(x: a, y: b + n, width: n, height: f - b - n), CGRect(x: e, y: b + n, width: n, height: f - b - n)].enumerated() { c.image(p[i], in: q) }
        c.interpolationQuality = was; return true
    }

    /// A fine groove cut into the coat, with a strip of enamel let into it up to a share of its length. Three points high.
    static func groove(_ c: CGContext, x: CGFloat, y: CGFloat, width: CGFloat, share: CGFloat, _ color: CGColor) {
        guard Wall.ready else { c.fill(CGRect(x: x, y: y + 0.5, width: width, height: 2), P.ruleSoft); if share > 0 { c.fill(CGRect(x: x, y: y + 0.5, width: max(2, width * min(share, 1)), height: 2), color) }; return }
        c.fill(CGRect(x: x, y: y, width: width, height: 2.5), P.dark ? .hex(0x000000, 0.42) : .hex(0x13221D, 0.09)); c.fill(CGRect(x: x, y: y, width: width, height: 0.5), P.dark ? .hex(0x000000, 0.45) : .hex(0x13221D, 0.17)); c.fill(CGRect(x: x, y: y + 2.5, width: width, height: 0.5), .hex(0xFFFFFF, P.dark ? 0.085 : 0.70))
        guard share > 0 else { return }; let w = max(2, width * min(share, 1)), white = CGColor.hex(0xFFFFFF)
        c.fill(CGRect(x: x, y: y, width: w, height: 3), color); c.fill(CGRect(x: x, y: y, width: w, height: 0.5), color.mixed(white, P.dark ? 0.30 : 0.42)); c.fill(CGRect(x: x, y: y + 2.5, width: w, height: 0.5), color.mixed(.hex(0x000000), 0.30))
    }

    static let railHeight: CGFloat = 9
    /// A thin glass tube with brass ends, filled up to a share of its length.
    static func rail(_ c: CGContext, x: CGFloat, y: CGFloat, width: CGFloat, share: CGFloat, _ color: CGColor) -> Bool {
        let r = CGRect(x: x, y: y, width: width, height: railHeight); guard draw(c, .rail, r) else { return false }
        let a = r.minX + 2, b = r.maxX - 2; if share > 0 { pour(c, .filling, r, a, a + max(2.5, (b - a) * min(share, 1)), color, round: 3.2) }; return true
    }
    /// One wide glass vessel lying down, with several fillings one after another and a brass collar between each two.
    static func vessel(_ c: CGContext, _ r: CGRect, _ parts: [(share: CGFloat, color: CGColor)]) -> Bool {
        guard draw(c, .vessel, r) else { return false }; let a = r.minX + 2, b = r.maxX - 2; var x = a, ends: [CGFloat] = []
        for q in parts { let w = (b - a) * max(0, min(q.share, 1)); pour(c, .wine, r, x, x + w, q.color, round: 0); x += w; ends.append(x) }
        for e in ends where e > a + 4 && e < b - 3 { draw(c, .collar, CGRect(x: e - 1.4, y: r.minY, width: 2.8, height: r.height)) }; return true
    }
}

/// How readings are drawn. By day each is a sheet of coloured acrylic cut to its shape, with light on its edge and a shadow
/// falling away from the light; by night it glows behind dark glass. The outline is always exactly the reading.
enum Cut {
    private static func black(_ a: CGFloat) -> CGColor { CGColor(srgbRed: 0, green: 0, blue: 0, alpha: a) }
    private static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    /// What an edge throws around itself, drawn before the thing itself.
    static func cast(_ c: CGContext, _ edge: CGPath, _ color: CGColor, fine: Bool = false) {
        c.saveGState(); c.setLineJoin(.round); if !P.dark { c.translateBy(x: fine ? 0.9 : 2.0, y: fine ? 1.1 : 1.6) }
        let steps: [(CGFloat, CGFloat)] = P.dark ? (fine ? [(4.5, 0.16)] : [(19, 0.018), (15, 0.024), (11.5, 0.032), (8.5, 0.042), (6, 0.058), (3.8, 0.085)]) : (fine ? [(2.4, 0.09)] : [(6.4, 0.045), (3.6, 0.07), (1.5, 0.10)])
        for (w, a) in steps { c.addPath(edge); c.setStrokeColor(P.dark ? color.alpha(a) : black(a)); c.setLineWidth(w); c.strokePath() }
        c.restoreGState()
    }
    private static func path(_ runs: [[CGPoint]], down: CGFloat? = nil) -> CGPath {
        let p = CGMutablePath(); for r in runs where r.count > 1 { p.addLines(between: r); if let y = down { p.addLine(to: CGPoint(x: r[r.count - 1].x, y: y)); p.addLine(to: CGPoint(x: r[0].x, y: y)); p.closeSubpath() } }; return p
    }
    /// A sheet from its cut edge down to the bottom.
    static func sheet(_ c: CGContext, _ runs: [[CGPoint]], bottom: CGFloat, _ color: CGColor, rough: Bool) {
        let edge = path(runs); if Panel.ready { cast(c, edge, color, fine: rough) }
        c.addPath(path(runs, down: bottom)); c.setFillColor(color); c.fillPath()
        guard Panel.ready else { c.addPath(edge); c.setStrokeColor(P.ground); c.setLineWidth(1.5); c.strokePath(); return }
        if P.dark { c.addPath(edge); c.setStrokeColor(color.mixed(white, 0.42)); c.setLineWidth(1.25); c.strokePath(); return }
        // Light runs along the whole edge, and more of it where the edge faces the upper left. Points run from right to left.
        let lit = CGMutablePath()
        for r in runs { for i in 1..<max(r.count, 1) { let q = r[i], p = r[i - 1]; if (q.y - p.y) / max(p.x - q.x, 0.01) > 0.25 { if lit.isEmpty || lit.currentPoint != p { lit.move(to: p) }; lit.addLine(to: q) } } }
        c.saveGState(); c.translateBy(x: 0, y: 0.6); c.setLineWidth(1.2)
        c.addPath(edge); c.setStrokeColor(color.mixed(white, 0.34)); c.strokePath(); c.addPath(lit); c.setStrokeColor(color.mixed(white, 0.58)); c.strokePath()
        c.restoreGState()
    }
    /// A line, with a film of its colour down to nought where that helps to read it.
    static func line(_ c: CGContext, _ runs: [[CGPoint]], zero: CGFloat, _ color: CGColor, wash: Bool, rough: Bool) {
        let edge = path(runs); if wash { c.addPath(path(runs, down: zero)); c.setFillColor(color.alpha(P.dark ? 0.22 : 0.16)); c.fillPath() }
        if Panel.ready { cast(c, edge, color, fine: rough) }
        c.addPath(edge); c.setStrokeColor(color); c.setLineWidth(Panel.ready ? 2 : 1.75); c.strokePath(); if !Panel.ready || rough { return }
        c.saveGState(); if !P.dark { c.translateBy(x: -0.3, y: -0.4) }; c.addPath(edge); c.setStrokeColor(color.mixed(white, P.dark ? 0.6 : 0.5)); c.setLineWidth(0.6); c.strokePath(); c.restoreGState()
    }
}
