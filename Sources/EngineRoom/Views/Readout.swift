//  Readout.swift
//  The panel at the top of each page, and the bars and layers used further down.

import AppKit

/// One or two large figures with a plain sentence, and the smaller figures that go with them.
final class Readout: Board {
    static let height: CGFloat = 92
    struct Dial { let label: String, value: String, note: String; init(_ l: String, _ v: String, _ n: String = "") { label = l; value = v; note = n } }
    var figures: [(String, String)] = [], line = "", dials: [Dial] = []
    override func paint(_ c: CGContext) {
        wipe(c, P.ground)
        let left = clamp(bounds.width * 0.37, 300, 460), two = figures.count > 1, f = Type.din(!two ? 60 : left >= 370 ? 42 : left >= 335 ? 38 : 32), u = Type.din(!two ? 23 : left >= 370 ? 16 : left >= 335 ? 15 : 13.5)
        for (i, g) in figures.enumerated() {
            let x = CGFloat(i) * left * 0.5 - Ink.start(g.0, f) + 1      // the ink starts where the smaller text's does, whatever the first figure is
            let a = c.text(g.0, f, P.ink, x: x, y: 50); c.text(g.1, u, P.dim, x: x + a + 5, y: 50)
        }
        c.paragraph(line, Type.text(13), P.dim, in: CGRect(x: 0, y: 58, width: left - 22, height: 36), leading: 1.3, lines: 2)
        let room = bounds.width - left, n = min(dials.count, max(1, Int(room / 104))), w = room / CGFloat(max(n, 1))
        for (i, d) in dials.prefix(n).enumerated() {
            let x = left + CGFloat(i) * w; c.hair(y0: 6, y1: 80, x: x, P.rule)
            c.text(d.label, Type.text(11.5), P.dim, x: x + 14, y: 19, max: w - 18)
            c.text(d.value, Type.din(21), P.ink, x: x + 14, y: 48, max: w - 16)
            c.text(d.note, Type.text(11), P.dim, x: x + 14, y: 70, max: w - 18)
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { figures.map { "\($0.0) \($0.1)" }.joined(separator: ", ") + ". \(line) " + dials.map { "\($0.label): \($0.value) \($0.note)" }.joined(separator: ". ") }
}

/// Labelled bars: volumes, fans, temperatures.
final class Bars: Board {
    struct Item { let label: String, value: String, note: String, share: CGFloat, color: () -> CGColor, icon: (bundle: String, glyph: String)?; var act: (() -> Void)?
        /// The colour is asked for when it is drawn, so it follows a change between light and dark.
        init(_ l: String, _ v: String, note: String = "", share: Float, _ c: @escaping @autoclosure () -> CGColor, icon: (bundle: String, glyph: String)? = nil, act: (() -> Void)? = nil) { label = l; value = v; self.note = note; self.share = CGFloat(clamp(share.isFinite ? share : 0, 0, 1)); color = c; self.icon = icon; self.act = act } }
    var title = "", side = "", none = ""
    var items: [Item] = [] { didSet { needsDisplay = true } }
    var tall = false                                                             // a second line under each bar
    private var step: CGFloat { tall ? 54 : 34 }
    override var bleed: CGFloat { 12 }                                           // for the brass ends
    var height: CGFloat { Head.height + CGFloat(max(items.count, 1)) * step }
    private var hoverRow: Int? { didSet { if hoverRow != oldValue { needsDisplay = true } } }
    private var area: NSTrackingArea?
    convenience init(_ t: String, tall: Bool = false) { self.init(); title = t; self.tall = tall }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); Head.draw(c, title, side, in: bounds); let f = Type.text(12.5), v = Type.digits(12, .medium)
        if items.isEmpty { c.text(none, Type.text(12), P.faint, x: 0, y: Head.height + 14, max: bounds.width) }
        for (i, q) in items.enumerated() {
            let y = Head.height + CGFloat(i) * step; if y + step > bounds.height + 1 { break }
            if hoverRow == i && q.act != nil { c.fill(CGRect(x: -6, y: y - 2, width: bounds.width + 12, height: step - 3), P.lift) }
            var x: CGFloat = 0; if let k = q.icon { c.icon(bundle: k.bundle, glyph: k.glyph, in: CGRect(x: 0, y: y + 1, width: 16, height: 16), ink: P.dim); x = 23 }
            let w = c.text(q.value, v, P.ink, x: bounds.width, y: y + 14, .right); c.text(q.label, f, P.ink, x: x, y: y + 14, max: bounds.width - w - 14 - x)
            if Panel.rail(c, x: 3, y: y + 20, width: bounds.width - 6, share: q.share, q.color()) { if tall { c.text(q.note, Type.text(11), P.dim, x: 0, y: y + 44, max: bounds.width) }; continue }
            let b = CGRect(x: 0, y: y + 21, width: bounds.width, height: 6); c.fill(b, radius: 1.5, P.well); if q.share > 0 { c.fill(CGRect(x: 0, y: b.minY, width: max(2, b.width * q.share), height: 6), radius: 1.5, q.color()) }
            if tall { c.text(q.note, Type.text(11), P.dim, x: 0, y: y + 42, max: bounds.width) }
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self); addTrackingArea(a); area = a
    }
    private func row(_ e: NSEvent) -> Int? { let i = Int(floor((convert(e.locationInWindow, from: nil).y - Head.height) / step)); return i >= 0 && i < items.count ? i : nil }
    override func mouseMoved(with e: NSEvent) { hoverRow = row(e) }
    override func mouseExited(with e: NSEvent) { hoverRow = nil }
    override func mouseUp(with e: NSEvent) { if let i = row(e) { items[i].act?() } }
    override var mouseDownCanMoveWindow: Bool { false }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { title + ". " + items.map { "\($0.label): \($0.value) \($0.note)" }.joined(separator: ". ") }
}

/// Memory as one bar, with what each part means written under it.
final class MemoryLayers: Board {
    static let height: CGFloat = 128
    override var bleed: CGFloat { 12 }                                           // for the brass ends
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); let m = Store.shared.host.memory, total = CGFloat(max(m.total, 1)); if m.total == 0 { return }
        let squeezed = m.compressor_holds > m.compressed && m.compressed > 0 ? "\(Fmt.memory(m.compressor_holds)) squeezed to fit" : "Squeezed to save room"
        let parts: [(String, UInt64, String, CGColor)] = [("Wired", m.wired, "Held by macOS and graphics. Stays put.", P.memory[0]), ("Apps", m.app, "What running programs hold.", P.memory[1]), ("Compressed", m.compressed, squeezed, P.memory[2]),
                                                          ("Cached files", m.cached, "Given up the moment it is needed.", P.memory[3]), ("Free", m.free, "Not used for anything yet.", P.well)]
        let bar = CGRect(x: 0, y: 2, width: bounds.width, height: 30); var x: CGFloat = 0
        let real = Panel.vessel(c, CGRect(x: 10, y: 4, width: bounds.width - 20, height: 29), parts.prefix(4).map { (CGFloat($0.1) / total, $0.3) })
        for (i, p) in parts.enumerated() where !real {
            let w = CGFloat(p.1) / total * bar.width; c.fill(CGRect(x: x, y: bar.minY, width: max(0, w - (i < 4 ? 2 : 0)), height: bar.height), p.3); if i == 4 && w > 3 { c.stroke(CGRect(x: x + 0.5, y: bar.minY + 0.5, width: w - 1, height: bar.height - 1), radius: 0, P.rule) }; x += w
        }
        let w = bounds.width / 5
        for (i, p) in parts.enumerated() {
            let l = CGFloat(i) * w; c.fill(CGRect(x: l, y: 47, width: 10, height: 10), radius: 1.5, p.3); if i == 4 { c.stroke(CGRect(x: l + 0.5, y: 47.5, width: 9, height: 9), radius: 1.5, P.rule) }
            c.text(p.0, Type.text(12), P.dim, x: l + 16, y: 56, max: w - 20); c.text(Fmt.memory(p.1), Type.din(20), P.ink, x: l, y: 80, max: w - 10)
            c.paragraph(p.2, Type.text(11), P.dim, in: CGRect(x: l, y: 88, width: w - 18, height: 32), lines: 2)
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { let m = Store.shared.host.memory; return "Wired \(Fmt.memory(m.wired)), apps \(Fmt.memory(m.app)), compressed \(Fmt.memory(m.compressed)), cached files \(Fmt.memory(m.cached)), free \(Fmt.memory(m.free))" }
}

/// Lines of text with a figure on the right: who keeps the Mac awake, disks, interfaces.
final class Lines: Board {
    struct Item { let title: String, text: String, value: String }
    var title = "", side = "", none = "Nothing"
    var items: [Item] = [] { didSet { needsDisplay = true } }
    static let step: CGFloat = 42
    var height: CGFloat { Head.height + CGFloat(max(items.count, 1)) * Lines.step }
    convenience init(_ t: String, none: String) { self.init(); title = t; self.none = none }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); Head.draw(c, title, side, in: bounds)
        if items.isEmpty { c.text(none, Type.text(12), P.faint, x: 0, y: Head.height + 14); return }
        for (i, q) in items.enumerated() {
            let y = Head.height + CGFloat(i) * Lines.step; if y + Lines.step > bounds.height + 1 { break }
            let w = c.text(q.value, Type.digits(12, .medium), P.ink, x: bounds.width, y: y + 14, .right); c.text(q.title, Type.text(12.5), P.ink, x: 0, y: y + 14, max: bounds.width - w - 14)
            c.text(q.text, Type.text(11), P.dim, x: 0, y: y + 30, max: bounds.width); if i < items.count - 1 { c.hair(x0: 0, x1: bounds.width, y: y + Lines.step - 4, P.ruleSoft) }
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { title + ". " + (items.isEmpty ? none : items.map { "\($0.title), \($0.text), \($0.value)" }.joined(separator: ". ")) }
}
