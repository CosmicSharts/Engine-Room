//  Counter.swift
//  A mechanical counter: number drums behind a brass window, put together from Art/counter.py's pictures.

import AppKit

enum Counter {
    private static let cell: CGFloat = 24, slim: CGFloat = 9, high: CGFloat = 36, rim: CGFloat = 3.6
    private static let shape = Art.Shape(2.04, 0.60, 1.80, 0.36, (0.24, 0, 0.24, 0))
    private static var frame: (key: String, image: CGImage)?
    static func forget() { frame = nil }
    /// Draws `text` on drums, the last one at the right, with its unit beside the window. False when there are no pictures, or the number has no place on drums or in `r`.
    static func draw(_ c: CGContext, _ text: String, _ unit: String, in r: CGRect, idle: Bool) -> Bool {
        let s = abs(c.ctm.a), signs = Array(text), marks = signs.filter { !$0.isNumber }.count, u = Type.text(13), room = r.width - rim * 2 - (9 + Ink.width("mWh", u)) - slim * 2, fits = max(Int(room / cell), 0), n = min(6, fits), digits = signs.count - marks, most = unit.isEmpty ? Int((r.width - rim * 2 - slim * 2) / cell) : fits
        guard Art.has("counter"), signs.allSatisfy({ "0123456789.:".contains($0) }), marks <= 2, digits <= most, n > 0 else { return false }; let count = max(n, digits), w = CGFloat(count) * cell + slim * 2
        // Everything on whole pixels: the drums are drawn at exactly the size they are kept in
        func e(_ v: CGFloat) -> CGFloat { (v * s).rounded() / s }; let hole = CGRect(x: e(r.minX + rim), y: e(r.midY - high / 2), width: w, height: high), key = "\(count) \(s) \(P.dark)", q = shape.around(hole)
        if frame?.key != key { guard let src = Art.image("counter", 0), let i = Art.stretch(src, shape, q.size, 1, scale: s) else { return false }; frame = (key, i) }
        let was = c.interpolationQuality; c.interpolationQuality = .none; defer { c.interpolationQuality = was }
        if let f = frame { c.image(f.image, in: CGRect(x: e(q.minX), y: e(q.minY), width: CGFloat(f.image.width) / s, height: CGFloat(f.image.height) / s)) }
        var x = hole.minX; func lay(_ k: Int, _ w: CGFloat) { if let i = Art.image("counter", k, CGSize(width: w, height: high), scale: s, keep: true) { c.image(i, in: CGRect(x: x, y: hole.minY, width: w, height: high)) }; x += w }
        let spare = CGFloat(2 - marks) * slim                              // what the signs leave over goes to the first blank drum
        if digits < count { for i in digits..<count { lay(11, cell + (i == digits ? spare : 0)) } } else { for _ in marks..<2 { lay(14, slim) } }
        for d in signs { if let v = d.wholeNumberValue { lay(1 + v, cell) } else { lay(d == "." ? 12 : 13, slim) } }
        if idle { c.fill(hole, CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.42)) }
        if !unit.isEmpty { c.text(unit, u, P.dim, x: hole.maxX + rim + 9, y: CGContext.middle(u, r.midY)) }; return true
    }
}
