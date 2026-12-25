//  PastBoard.swift
//  What one app used over the past day, week or month, from the history kept on this Mac.

import AppKit

final class PastBoard: Board {
    private var name = "", whole = false, past: Archive.Past?, at = 0.0, asked = 0
    private var hover: Int? { didSet { if hover != oldValue { needsDisplay = true } } }
    private var span = 0
    override var bleed: CGFloat { 10 }                                           // for the edges of the slots
    private lazy var spans = Tabs(["Day", "Week", "Month"], selected: 0) { [weak self] in self?.span = $0; self?.ask() }
    private static let seconds = [86400, 7 * 86400, 30 * 86400], slots = [96, 84, 90], top: CGFloat = 40, rowHeight: CGFloat = 74
    override init(frame: NSRect) { super.init(frame: frame); addSubview(spans) }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); spans.frame = CGRect(x: -9, y: -8, width: 240, height: 28) }
    /// `whole`: the process shown is one of several, and the history only knows the app they belong to.
    func show(_ n: String, whole w: Bool) { whole = w; if n == name { return }; name = n; past = nil; hover = nil; needsDisplay = true; if !isHidden { ask() } }
    func tick() { if past == nil || Store.shared.host.time - at > 30 { ask() } }
    private func ask() {
        guard !name.isEmpty else { return }; at = Store.shared.host.time; asked += 1; let mine = asked
        Archive.shared.past(name, last: PastBoard.seconds[span], slots: PastBoard.slots[span]) { [weak self] a in guard let s = self, s.asked == mine else { return }; s.past = a; s.needsDisplay = true }
    }
    private func rows(_ p: Archive.Past) -> [Resource] { Resource.allCases.filter { p.seconds[$0.rawValue] > 0 } }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); let W = bounds.width; guard let p = past else { return }
        guard Settings.history else { c.paragraph("The history is switched off in Settings.", Type.text(12), P.dim, in: CGRect(x: 0, y: PastBoard.top, width: W, height: 40), lines: 2); return }
        let list = rows(p); if list.isEmpty { c.paragraph("Nothing on record. An app is noted for each minute in which it is among the five busiest.", Type.text(12), P.dim, in: CGRect(x: 0, y: PastBoard.top, width: W, height: 60), lines: 3); return }
        var y = PastBoard.top; let n = p.means[0].count, step = W / CGFloat(n)
        for r in list {
            let i = r.rawValue; if y + 62 > bounds.height - 36 { break }; let box = CGRect(x: 0, y: y + 20, width: W, height: 36), peak = max(p.means[i].filter(\.isFinite).max() ?? 0, .leastNonzeroMagnitude)
            c.text(r.title, Type.text(11.5), P.dim, x: 0, y: y + 13)
            if let k = hover, k < n { let v = p.means[i][k]; c.text(v.isFinite ? Entity.format(r, v) : "not in the top five", v.isFinite ? Type.din(16) : Type.text(11.5), v.isFinite ? P.ink : P.faint, x: W, y: y + 14, .right) }
            else { let w = c.text("on average, up to \(Entity.format(r, p.peaks[i]))", Type.text(11), P.dim, x: W, y: y + 13, .right); c.text(Entity.format(r, Float(p.sums[i] / max(p.seconds[i], 1))), Type.din(16), P.ink, x: W - w - 6, y: y + 14, .right) }
            let real = Panel.draw(c, .slot, box); c.saveGState(); if real { c.addPath(CGPath(roundedRect: box, cornerWidth: 3, cornerHeight: 3, transform: nil)); c.clip() }
            c.setFillColor(P.hue(r)); for k in 0..<n where p.means[i][k].isFinite && p.means[i][k] > 0 { let h = max(1, CGFloat(p.means[i][k] / peak) * box.height); if hover == nil || hover == k { c.fill(CGRect(x: CGFloat(k) * step, y: box.maxY - h, width: max(step - 0.7, 1), height: h)) } else { c.setAlpha(0.45); c.fill(CGRect(x: CGFloat(k) * step, y: box.maxY - h, width: max(step - 0.7, 1), height: h)); c.setAlpha(1) } }
            c.restoreGState(); if !real { c.hair(x0: 0, x1: W, y: box.maxY, P.rule) }; y += PastBoard.rowHeight
        }
        // The hours or days below, and what the figures stand for
        let f = Type.text(10.5), from = Double(p.from), all = Double(p.to - p.from); y -= 3
        if let k = hover, k < n { let a = from + Double(k * p.width); c.text(span == 0 ? "\(Fmt.day(a)) to \(Fmt.shortTime(a + Double(p.width)))" : Fmt.day(a), Type.text(10.5, .medium), P.ink, x: clamp((CGFloat(k) + 0.5) * step, 44, W - 44), y: y, .center) }
        else { c.text(Fmt.day(from), f, P.dim, x: 0, y: y); c.text("now", f, P.dim, x: W, y: y, .right); if span == 0 { c.text(Fmt.day(from + all / 2), f, P.dim, x: W / 2, y: y, .center) } }
        var note = "Seen among the five busiest for \(Fmt.duration(p.seconds.max() ?? 0)) in all."; if whole { note = "All of \(name). " + note }; if let s = p.since { note += " The record begins \(Fmt.day(Double(s)).replacingOccurrences(of: "Yesterday", with: "yesterday"))." }
        c.paragraph(note, Type.text(11), P.dim, in: CGRect(x: 0, y: y + 10, width: W, height: 44), lines: 3)
    }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)) }
    override func mouseMoved(with e: NSEvent) { let q = convert(e.locationInWindow, from: nil); guard let p = past, q.y > PastBoard.top, q.y < PastBoard.top + CGFloat(rows(p).count) * PastBoard.rowHeight else { hover = nil; return }; hover = clamp(Int(q.x / (bounds.width / CGFloat(p.means[0].count))), 0, p.means[0].count - 1) }
    override func mouseExited(with e: NSEvent) { hover = nil }
    override var mouseDownCanMoveWindow: Bool { false }
}
