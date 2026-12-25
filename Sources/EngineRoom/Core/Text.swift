//  Text.swift
//  Text drawn straight through Core Text. Lines are remembered because most figures on screen repeat.

import AppKit

struct Face {
    let font: CTFont, id: Int, size: CGFloat, ascent: CGFloat, descent: CGFloat, cap: CGFloat
    fileprivate init(_ f: NSFont, _ id: Int) {
        font = f as CTFont; self.id = id; size = f.pointSize
        ascent = CTFontGetAscent(font); descent = CTFontGetDescent(font); cap = CTFontGetCapHeight(font)
    }
    var ns: NSFont { font as NSFont }
    var height: CGFloat { ceil(ascent + descent) }
}

enum Type {
    private static var made: [Int: Face] = [:]
    private static func face(_ key: Int, _ make: () -> NSFont) -> Face {
        if let f = made[key] { return f }
        let f = Face(make(), key); made[key] = f; return f
    }
    private static func key(_ kind: Int, _ size: CGFloat, _ w: NSFont.Weight = .regular) -> Int { kind << 24 | Int(size * 8) << 8 | Int((w.rawValue + 1) * 50) }

    /// DIN, for readouts and headings: the lettering of instrument plates.
    static func din(_ s: CGFloat) -> Face { face(key(1, s)) { NSFont(name: "DINAlternate-Bold", size: s) ?? .systemFont(ofSize: s, weight: .bold) } }
    static func text(_ s: CGFloat, _ w: NSFont.Weight = .regular) -> Face { face(key(2, s, w)) { .systemFont(ofSize: s, weight: w) } }
    /// Figures that line up in columns.
    static func digits(_ s: CGFloat, _ w: NSFont.Weight = .regular) -> Face { face(key(3, s, w)) { .monospacedDigitSystemFont(ofSize: s, weight: w) } }
    static func mono(_ s: CGFloat) -> Face { face(key(4, s)) { .monospacedSystemFont(ofSize: s, weight: .regular) } }
}

/// A line worked out once: which glyphs, and how far along each stands. Core Text's own lines take twenty times the memory, so only
/// what needs a second font keeps one, such as an emoji or another script.
struct Line { fileprivate let from: Int, count: Int, own: CTLine?; let width: CGFloat }
enum Align { case left, right, center }

enum Ink {
    private struct Key: Hashable { let s: String; let f: Int; let w: Int }
    private static var cache: [Key: Line] = [:], glyphs = ContiguousArray<CGGlyph>(), along = ContiguousArray<Float>(), spot = [CGPoint](repeating: .zero, count: 256), starts: [Key: CGFloat] = [:]
    static func forget() { cache = [:]; glyphs = []; along = []; starts = [:] }
    private static let fromContext = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    static func line(_ s: String, _ f: Face, max: CGFloat = .infinity, middle: Bool = false) -> Line {
        let plain = Key(s: s, f: f.id, w: 0)
        let full: Line
        if let hit = cache[plain] { full = hit } else {
            if cache.count > 6000 { cache.removeAll(keepingCapacity: true); glyphs.removeAll(keepingCapacity: true); along.removeAll(keepingCapacity: true) }
            full = pack(make(s, f), f); cache[plain] = full
        }
        guard full.width > max, max > 0 else { return full }
        let k = Key(s: s, f: f.id, w: Int(max) * 2 + (middle ? 1 : 0) + 1)
        if let hit = cache[k] { return hit }
        let whole = make(s, f), l = pack(middle ? CTLineCreateTruncatedLine(whole, Double(max), .middle, make("…", f)) ?? make("…", f) : cut(s, f, whole, max), f); cache[k] = l; return l
    }
    /// As much of the start as fits, with no stray dot, comma or space in front of the ellipsis.
    private static func cut(_ s: String, _ f: Face, _ full: CTLine, _ max: CGFloat) -> CTLine {
        let dots = make("…", f), u = s as NSString; var n = Swift.min(CTLineGetStringIndexForPosition(full, CGPoint(x: Swift.max(0, max - wide(dots)), y: 0)), u.length)
        while n > 0 {
            if n < u.length { n = u.rangeOfComposedCharacterSequence(at: n).location; if n == 0 { break } }
            var head = Substring(u.substring(to: n)); while let c = head.last, " .,:;-–_/(".contains(c) { head.removeLast() }
            let l = make(head + "…", f); if wide(l) <= max + 0.25 { return l }; n -= 1
        }
        return dots
    }
    private static func make(_ s: String, _ f: Face) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: f.ns, fromContext: true])) }
    private static func wide(_ l: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) }
    private static func pack(_ l: CTLine, _ f: Face) -> Line {
        let from = glyphs.count, w = wide(l); func itself() -> Line { glyphs.removeSubrange(from...); along.removeSubrange(from...); return Line(from: 0, count: 0, own: l, width: w) }
        for r in CTLineGetGlyphRuns(l) as! [CTRun] {
            let n = CTRunGetGlyphCount(r); guard n > 0 else { continue }; guard n < 2000, let g = (CTRunGetAttributes(r) as NSDictionary)[kCTFontAttributeName as String], CFEqual(g as CFTypeRef, f.font), CTRunGetTextMatrix(r).isIdentity else { return itself() }
            if spot.count < n { spot = [CGPoint](repeating: .zero, count: n) }; var q = [CGGlyph](repeating: 0, count: n); CTRunGetGlyphs(r, CFRange(), &q); CTRunGetPositions(r, CFRange(), &spot)
            for i in 0..<n where spot[i].y != 0 { return itself() }; glyphs.append(contentsOf: q); for i in 0..<n { along.append(Float(spot[i].x)) }
        }
        if spot.count < glyphs.count - from { spot = [CGPoint](repeating: .zero, count: glyphs.count - from) }; return Line(from: from, count: glyphs.count - from, own: nil, width: w)
    }
    static func draw(_ l: Line, _ f: Face, in c: CGContext) {
        if let o = l.own { CTLineDraw(o, c); return }; if l.count == 0 { return }
        for i in 0..<l.count { spot[i] = CGPoint(x: CGFloat(along[l.from + i]), y: 0) }
        glyphs.withUnsafeBufferPointer { CTFontDrawGlyphs(f.font, $0.baseAddress! + l.from, spot, l.count, c) }
    }
    /// How far in the ink of a line starts, which for large figures can be seen.
    static func start(_ s: String, _ f: Face) -> CGFloat { let k = Key(s: s, f: f.id, w: 0); if let x = starts[k] { return x }; if starts.count > 400 { starts = [:] }; let x = CTLineGetBoundsWithOptions(make(s, f), .useGlyphPathBounds).minX; starts[k] = x; return x }
    static func width(_ s: String, _ f: Face) -> CGFloat { line(s, f).width }
}

extension CGContext {
    /// Draws one line with its baseline at y and returns the width used.
    @discardableResult
    func text(_ s: String, _ f: Face, _ color: CGColor, x: CGFloat, y: CGFloat, _ align: Align = .left, max: CGFloat = .infinity, middle: Bool = false) -> CGFloat {
        if s.isEmpty { return 0 }
        let l = Ink.line(s, f, max: max, middle: middle)
        let at = align == .left ? x : align == .right ? x - l.width : x - l.width / 2
        setFillColor(color); textPosition = CGPoint(x: at, y: y); Ink.draw(l, f, in: self)
        return l.width
    }
    /// Baseline that centres capital letters on a line.
    static func middle(_ f: Face, _ y: CGFloat) -> CGFloat { (y + f.cap / 2).rounded(.toNearestOrAwayFromZero) }

    /// Wrapped text; returns the height used. Pass draw: false to measure.
    @discardableResult
    func paragraph(_ s: String, _ f: Face, _ color: CGColor, in r: CGRect, leading: CGFloat = 1.32, lines: Int = .max, align: Align = .left, draw: Bool = true) -> CGFloat {
        let step = (f.size * leading).rounded()
        var y = r.minY; var n = 0
        for part in Paragraph.wrap(s, f, r.width, lines) {
            if draw { text(part, f, color, x: align == .left ? r.minX : align == .right ? r.maxX : r.midX, y: (y + step / 2 + f.cap / 2).rounded(), align, max: r.width) }
            y += step; n += 1
        }
        return CGFloat(n) * step
    }
}

enum Paragraph {
    private struct Key: Hashable { let s: String; let f: Int; let w: Int; let n: Int }
    private static var cache: [Key: [String]] = [:]
    static func forget() { cache = [:] }
    /// "53 min" and "14.9 W" stay on one line: the space after a figure becomes one that does not break.
    private static let figure = try! NSRegularExpression(pattern: "(?<=\\d) (?=[\\p{L}°])|(?<=\\d [hd]) (?=\\d)")
    private static func bound(_ s: String) -> String { figure.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "\u{A0}") }
    static func wrap(_ s: String, _ f: Face, _ width: CGFloat, _ limit: Int = .max) -> [String] {
        if s.isEmpty || width < 8 { return [] }
        let k = Key(s: s, f: f.id, w: Int(width), n: limit)
        if let hit = cache[k] { return hit }
        if cache.count > 800 { cache.removeAll(keepingCapacity: true) }
        let b = bound(s), a = NSAttributedString(string: b, attributes: [.font: f.ns]), t = CTTypesetterCreateWithAttributedString(a), u = b as NSString
        var at = 0; var out: [String] = []
        while at < u.length {
            if out.count == limit - 1 { out.append(u.substring(from: at).replacingOccurrences(of: "\n", with: " ")); break }
            var n = CTTypesetterSuggestLineBreak(t, at, Double(width)); if n <= 0 { n = 1 }
            out.append(u.substring(with: NSRange(location: at, length: n)).trimmingCharacters(in: .whitespacesAndNewlines)); at += n
        }
        cache[k] = out; return out
    }
    static func height(_ s: String, _ f: Face, _ width: CGFloat, leading: CGFloat = 1.32, lines: Int = .max) -> CGFloat {
        CGFloat(wrap(s, f, width, lines).count) * (f.size * leading).rounded()
    }
}

/// Small symbols, tinted and cached.
enum Glyph {
    private struct Key: Hashable { let n: String; let s: Int; let w: Int; let c: Int }
    private static var cache: [Key: NSImage] = [:], stamps: [Key: (CGImage, CGSize)] = [:]
    static func forget() { cache = [:]; stamps = [:] }
    private static func key(_ name: String, _ size: CGFloat, _ color: CGColor, _ weight: NSFont.Weight) -> Key {
        var n = 0; for v in color.components ?? [] { n = n << 8 | Int(v * 255) }; return Key(n: name, s: Int(size * 4), w: Int(weight.rawValue * 100), c: n)
    }
    static func image(_ name: String, _ size: CGFloat, _ color: CGColor, _ weight: NSFont.Weight = .regular) -> NSImage? {
        let k = key(name, size, color, weight)
        if let hit = cache[k] { return hit }
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color.ns]))
        guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return nil }
        i.isTemplate = false; cache[k] = i; return i
    }
    /// Symbols are worked out once and then stamped, as the same few come back on every row.
    private static func stamp(_ name: String, _ size: CGFloat, _ color: CGColor, _ weight: NSFont.Weight) -> (CGImage, CGSize)? {
        let k = key(name, size, color, weight); if let hit = stamps[k] { return hit }
        guard let i = image(name, size, color, weight) else { return nil }
        let w = i.size.width.rounded(.up), h = i.size.height.rounded(.up), s: CGFloat = 2
        guard let c = CGContext(data: nil, width: Int(w * s), height: Int(h * s), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: s, y: s); NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        i.draw(in: CGRect(x: (w - i.size.width) / 2, y: (h - i.size.height) / 2, width: i.size.width, height: i.size.height)); NSGraphicsContext.restoreGraphicsState()
        guard let g = c.makeImage() else { return nil }; if stamps.count > 1500 { stamps.removeAll() }
        stamps[k] = (g, CGSize(width: w, height: h)); return (g, CGSize(width: w, height: h))
    }
    static func draw(_ c: CGContext, _ name: String, center: CGPoint, size: CGFloat, _ color: CGColor, _ weight: NSFont.Weight = .regular) {
        guard let (g, s) = stamp(name, size, color, weight) else { return }
        c.image(g, in: CGRect(x: (center.x - s.width / 2).rounded(), y: (center.y - s.height / 2).rounded(), width: s.width, height: s.height))
    }
}
