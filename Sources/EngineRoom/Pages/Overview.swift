//  Overview.swift
//  The whole Mac at a glance: what it is doing, who is asking for it, and what deserves attention.

import AppKit

final class InsightsView: Board {
    var onShow: ((Insight) -> Void)?
    private var shown: [(Insight, CGFloat, CGFloat, CGRect)] = []        // top, height, where its button is
    private var hoverIndex: Int? { didSet { if hoverIndex != oldValue { needsDisplay = true } } }
    private var area: NSTrackingArea?
    private(set) var needed: CGFloat = 0
    private func words(_ i: Insight) -> String { !i.actionTitle.isEmpty ? i.actionTitle : i.entity != nil ? "Show it" : i.page != nil ? "Open \(i.page!.title)" : "" }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); Head.draw(c, "Worth knowing", "", in: bounds)
        let list = Insights.shared.list; shown = []; var y = Head.height + 2
        let tf = Type.text(12.5, .semibold), bf = Type.text(12), x: CGFloat = 24, w = bounds.width - x
        if list.isEmpty {
            Glyph.draw(c, "checkmark.circle", center: CGPoint(x: 8, y: y + 11), size: 13, P.good, .medium)
            c.text(Store.shared.ticks < 3 ? "Having a first look round" : "Nothing needs your attention", tf, P.ink, x: x, y: y + 15); needed = y + 30; return
        }
        for (n, i) in list.enumerated() {
            let th = Paragraph.height(i.title, tf, w, lines: 2), bh = Paragraph.height(i.text, bf, w, lines: 4), label = words(i), h = th + bh + (label.isEmpty ? 0 : 19) + 16
            if y + h > bounds.height && n > 0 { c.text("and \(list.count - n) more", Type.text(11.5), P.faint, x: x, y: min(y + 12, bounds.height - 4)); break }
            let (g, k) = switch i.level { case .warning: ("exclamationmark.triangle.fill", P.critical); case .notice: ("exclamationmark.triangle", P.warning); case .note: ("info.circle", P.dim); case .done: ("checkmark.circle", P.good) }
            Glyph.draw(c, g, center: CGPoint(x: 8, y: y + 9), size: 12.5, k, .medium)
            c.paragraph(i.title, tf, P.ink, in: CGRect(x: x, y: y, width: w, height: 60), lines: 2); c.paragraph(i.text, bf, P.dim, in: CGRect(x: x, y: y + th + 1, width: w, height: 90), lines: 4)
            var button = CGRect.zero
            if !label.isEmpty { let lw = Ink.width(label, Type.text(12, .medium)), by = y + th + bh + 14; c.text(label, Type.text(12, .medium), P.ink, x: x, y: by); c.fill(CGRect(x: x, y: by + 3, width: lw, height: hoverIndex == shown.count ? 2 : 1), hoverIndex == shown.count ? P.ink : P.brass); button = CGRect(x: x - 6, y: by - 14, width: lw + 12, height: 22) }
            shown.append((i, y, h, button)); y += h
            if n < list.count - 1 { c.hair(x0: x, x1: bounds.width, y: y - 7, P.ruleSoft) }
        }
        needed = y
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self); addTrackingArea(a); area = a
    }
    private func hit(_ e: NSEvent) -> Int? { let p = convert(e.locationInWindow, from: nil); return shown.firstIndex { $0.3.contains(p) } }
    override func mouseMoved(with e: NSEvent) { hoverIndex = hit(e) }
    override func mouseExited(with e: NSEvent) { hoverIndex = nil }
    override func mouseUp(with e: NSEvent) { if let i = hit(e) { onShow?(shown[i].0) } }
    override var mouseDownCanMoveWindow: Bool { false }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { "Worth knowing. " + (Insights.shared.list.isEmpty ? "Nothing needs your attention" : Insights.shared.list.map { $0.title + ". " + $0.text }.joined(separator: " ")) }
}

final class OverviewPage: ScrollPage {
    private let mimic = Mimic(), lists = Resource.allCases.map { TopList($0) }, insights = InsightsView()
    override var needs: Sampler.Needs { [.clocks, .power, .heat, .sockets] }
    override var heading: String { let s = Store.shared; return s.ticks == 0 ? "" : "Up for \(Fmt.duration(s.host.epoch - s.bootEpoch))" }
    override func build() {
        super.build(); canvas.add(mimic, insights); lists.forEach { canvas.addSubview($0) }
        mimic.onPick = { [weak self] in self?.shell.open($0) }
        for l in lists { l.onPick = { [weak self] in self?.shell.inspect($0) }; l.onTitle = { [weak self] in self?.shell.open(.of(l.resource)) } }
        insights.onShow = { [weak self] i in guard let s = self?.shell else { return }; if let a = i.action { a() } else if let e = i.entity { s.inspect(e) } else if let p = i.page { s.open(p) } }
    }
    override func arrange(_ w: CGFloat) -> CGFloat {
        let gap: CGFloat = w < 900 ? 24 : 30, side: CGFloat = clamp(w * 0.29, 232, 340), room = w - side - gap, cols = room > 1080 ? 6 : 3, lw = (room - gap * CGFloat(cols - 1)) / CGFloat(cols)
        // A tall window is shared between the drawing and the lists.
        let deep = CGFloat(6 / cols), least = cols == 6 ? 10 : 5, step = deep * TopList.rowHeight, spare = max(0, bounds.height - Mimic.height - 44 - deep * (Head.height + 18) - step * CGFloat(least))
        let more = clamp(Int(spare * 0.45 / step), 0, 3), tall = Mimic.height + min(spare - CGFloat(more) * step, 220), top = tall + 20
        place(mimic, 0, 4, w + Mimic.verge, tall)
        let rows = least + more, lh = Head.height + CGFloat(rows) * TopList.rowHeight, down = lh + 18
        for (i, l) in lists.enumerated() { l.rows = rows; place(l, CGFloat(i % cols) * (lw + gap), top + CGFloat(i / cols) * down, lw, lh) }
        let h = CGFloat(6 / cols) * down; place(insights, w - side, top, side, max(h - 18, bounds.height - top - 26)); return top + h
    }
    override func tick() { mimic.update(); lists.forEach { $0.needsDisplay = true }; insights.needsDisplay = true }
}
