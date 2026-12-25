//  History.swift
//  The past day, week or month, and the processes that have come and gone.

import AppKit

/// Averages as bars with the peak marked above, over hours or days.
final class PastChart: Board {
    var answer = Archive.Answer() { didSet { needsDisplay = true } }
    var resource = Resource.cpu, waiting = true
    private static let steps = [300, 600, 900, 1800, 3600, 7200, 10800, 14400, 21600, 86400, 172_800, 432_000]
    private var mouse: CGFloat? { didSet { needsDisplay = true } }
    private var area: NSTrackingArea?
    static let axis: CGFloat = 64
    /// The sheet the peaks are cut from, paler than the averages in front of it.
    static func pale(_ r: Resource) -> CGColor { P.dark ? CGColor.hex(0x09110F).mixed(P.hue(r), 0.40) : CGColor.hex(0xF7F9F3).mixed(P.hue(r), 0.30) }
    private var plot: CGRect { let e: CGFloat = Panel.ready ? ceil(Panel.frame) : 0; return CGRect(x: e, y: 8, width: max(1, floor(bounds.width - PastChart.axis - e * 2)), height: max(1, floor(bounds.height - 34 - e))) }
    static func format(_ r: Resource, _ v: Float) -> String { switch r { case .cpu, .gpu: Fmt.whole(v); case .memory: Fmt.memory(UInt64(max(v, 0))); case .energy: Fmt.watts(v); case .disk, .network: Fmt.rate(v) } }
    private static let day: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d"); return f }()
    private static let hour: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("HH:mm"); return f }()
    func point(_ x: CGFloat?) { mouse = x }
    /// The middle of the latest bar, for test pictures.
    var latest: CGFloat? { answer.slots.last.map { CGFloat((Double($0.t - answer.from) + Double(answer.width) / 2) / Double(max(answer.to - answer.from, 1))) * plot.width + plot.minX } }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); let real = Panel.ready, edge: CGFloat = real ? Panel.frame : 0, plot = plot, hue = P.hue(resource), from = answer.from, to = max(answer.to, from + 1), span = Double(to - from)
        let peak = answer.slots.map(\.peak).max() ?? 0, (top, parts): Plot.Scale = resource == .cpu || resource == .gpu ? (100, 4) : resource == .memory ? (Float(max(Store.shared.host.memory.total, 1)), 4) : Plot.scale(max(peak, resource == .energy ? 20 : 1e6))
        _ = Panel.draw(c, .window, plot)
        for k in 0...parts { let y = (plot.maxY - CGFloat(k) / CGFloat(parts) * plot.height).rounded(); if k > 0 || !real { c.fill(CGRect(x: plot.minX, y: min(y, plot.maxY - (real ? 1 : 0)), width: plot.width, height: 1), k == 0 ? P.rule : P.ruleSoft) }; c.text(k == 0 ? "0" : Fmt.trim(PastChart.format(resource, top * Float(k) / Float(parts))), Type.digits(10.5), P.dim, x: plot.maxX + 8 + edge, y: y + 4) }
        let cal = Calendar.current, step = PastChart.steps.first { CGFloat(span) / CGFloat($0) <= max(4, plot.width / 130) } ?? 432_000; var mark = cal.startOfDay(for: Date(timeIntervalSince1970: Double(from))).timeIntervalSince1970
        while !waiting && mark < Double(to) { if mark >= Double(from) { let x = plot.minX + CGFloat((mark - Double(from)) / span) * plot.width; if real { if x > plot.minX + 1 { c.fill(CGRect(x: x.rounded(), y: plot.minY, width: 0.5, height: plot.height), P.ruleSoft) } } else { c.fill(CGRect(x: x.rounded(), y: plot.maxY, width: 1, height: 5), P.rule) }
            let d = Date(timeIntervalSince1970: mark), l = step >= 86400 || mark == cal.startOfDay(for: d).timeIntervalSince1970 ? PastChart.day.string(from: d) : PastChart.hour.string(from: d); c.text(l, Type.text(10.5), P.dim, x: x, y: plot.maxY + (real ? 14 + edge : 18), x < plot.minX + 18 ? .left : .center) }
            mark = step < 86400 ? mark + Double(step) : cal.date(byAdding: .day, value: step / 86400, to: Date(timeIntervalSince1970: mark))?.timeIntervalSince1970 ?? mark + Double(step) }
        if answer.slots.isEmpty { if real { Panel.shade(c, plot, falling: true) }; c.text(waiting ? "" : "Nothing recorded for this stretch yet. A line is added every minute while Engine Room is open.", Type.text(12.5), P.dim, x: plot.midX, y: plot.minY + plot.height * 0.375 + 4, .center, max: plot.width - 20); return }
        let whole = CGFloat(Double(answer.width) / span) * plot.width; func y(_ v: Float) -> CGFloat { plot.maxY - CGFloat(clamp(v / top, 0, 1)) * plot.height }
        func left(_ s: Archive.Slot) -> CGFloat { plot.minX + CGFloat(Double(s.t - from) / span) * plot.width }
        let picked: (Archive.Slot, CGFloat)? = mouse.flatMap { m in answer.slots.last { m >= left($0) && m < left($0) + whole }.map { ($0, left($0)) } }
        // Two sheets cut to the readings, the averages in front of the peaks. Where nothing was recorded there is no sheet.
        c.saveGState(); c.clip(to: plot)
        func runs(_ v: (Archive.Slot) -> Float) -> [[CGPoint]] {
            var out: [[CGPoint]] = [], at: [CGPoint] = [], next = -1
            for s in answer.slots.reversed() { let x = left(s), h = min(y(v(s)), plot.maxY - 1); if s.t + answer.width != next, !at.isEmpty { out.append(at); at = [] }; at.append(CGPoint(x: min(x + whole, plot.maxX), y: h)); at.append(CGPoint(x: x, y: h)); next = s.t }
            if !at.isEmpty { out.append(at) }; return out
        }
        let fine = whole < 2.5; Cut.sheet(c, runs(\.peak), bottom: plot.maxY, PastChart.pale(resource), rough: true); Cut.sheet(c, runs(\.mean), bottom: plot.maxY, hue, rough: fine)
        if let (s, x) = picked { c.fill(CGRect(x: x, y: y(s.peak), width: max(1, whole), height: plot.maxY - y(s.peak)), CGColor.hex(0xFFFFFF, P.dark ? 0.22 : 0.30)) }
        if real { Panel.shade(c, plot, falling: true) }; c.restoreGState()
        guard let (s, x) = picked else { return }; let w = min(whole, plot.maxX - x)
        let f = Type.text(11.5), v = Type.digits(11.5, .medium), rows = [("Average", PastChart.format(resource, s.mean)), ("Highest", PastChart.format(resource, s.peak))], h = 34 + CGFloat(rows.count + s.top.count) * 18 + (s.top.isEmpty ? 0 : 10), bw: CGFloat = 230, left = x + 16 + bw > plot.maxX + 40
        let b = CGRect(x: left ? x - bw - 12 : x + w + 12, y: 14, width: bw, height: h); c.fill(CGRect(x: x + w / 2, y: plot.minY, width: 1, height: plot.height), P.ink.alpha(0.5)); c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: 2), blur: 10, color: CGColor(gray: 0, alpha: P.dark ? 0.5 : 0.18)); c.fill(b, radius: 5, P.plate); c.restoreGState(); if !Panel.draw(c, .key, b) { c.stroke(b.insetBy(dx: 0.5, dy: 0.5), radius: 5, P.rule) }
        c.text(Fmt.stretch(Double(s.t), min(Double(s.t + answer.width), Date().timeIntervalSince1970)), Type.din(13), P.ink, x: b.minX + 12, y: b.minY + 19); var yy = b.minY + 28
        for r in rows { let q = CGContext.middle(f, yy + 9); c.text(r.0, f, P.dim, x: b.minX + 12, y: q); c.text(r.1, v, P.ink, x: b.maxX - 12, y: q, .right); yy += 18 }
        if !s.top.isEmpty { c.hair(x0: b.minX + 12, x1: b.maxX - 12, y: yy + 4, P.rule); yy += 10 }
        for t in s.top { guard let n = Archive.shared.names[t.id] else { continue }; let q = CGContext.middle(f, yy + 9), val = Entity.format(resource, t.value); c.icon(bundle: n.bundle, glyph: n.glyph, in: CGRect(x: b.minX + 11, y: yy + 2, width: 14, height: 14), ink: P.dim); let vw = c.text(val, v, P.ink, x: b.maxX - 12, y: q, .right); c.text(n.name, f, P.ink, x: b.minX + 31, y: q, max: bw - vw - 52); yy += 18 }
    }
    override func updateTrackingAreas() { super.updateTrackingAreas(); if let a = area { removeTrackingArea(a) }; let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self); addTrackingArea(a); area = a }
    override func mouseMoved(with e: NSEvent) { mouse = convert(e.locationInWindow, from: nil).x }
    override func mouseExited(with e: NSEvent) { mouse = nil }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? { "\(resource.title) history. " + (answer.slots.isEmpty ? "Nothing recorded yet" : "Average \(PastChart.format(resource, answer.slots.map(\.mean).reduce(0, +) / Float(answer.slots.count)))") }
}

/// What the two shades of a bar stand for.
private final class PastKey: Board {
    var resource = Resource.cpu { didSet { needsDisplay = true } }
    static let width: CGFloat = 150
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); let f = Type.text(11.5), y = CGContext.middle(f, bounds.midY); var x = bounds.width
        for (n, k) in [("highest", PastChart.pale(resource)), ("average", P.hue(resource))] { x -= Ink.width(n, f); c.text(n, f, P.dim, x: x, y: y); x -= 14; c.fill(CGRect(x: x, y: y - 9, width: 9, height: 9), radius: 1.5, k); x -= 16 }
    }
}

/// A thin line, and a quiet note at the right of a row of tabs.
private final class Rule: Board { override func paint(_ c: CGContext) { wipe(c, P.ground); c.hair(x0: 0, x1: bounds.width, y: 0, P.rule) } }
private final class FootNote: Board { var text = "" { didSet { if text != oldValue { needsDisplay = true } } }; override func paint(_ c: CGContext) { wipe(c, P.ground); c.text(text, Type.text(11.5), P.dim, x: bounds.width, y: 21, .right, max: bounds.width - 8) } }

final class HistoryPage: ScrollPage {
    let chart = PastChart(); private let key = PastKey(); private let users = Bars("Who used the most")
    private lazy var which = Tabs(["The log", "Ended processes"], selected: 0) { [weak self] i in self?.log.isHidden = i != 0; self?.gone.isHidden = i != 1; self?.needsLayout = true; self?.tick() }
    private let rule = Rule(), note = FootNote()
    /// What happened, newest first: one plain sentence to a line.
    private let log = DataTable<Entry>([
        Column(id: "what", title: "What happened", width: 330, minWidth: 180, align: .left, cell: { Cell($0.title) }, key: { .text($0.title.lowercased()) }, draw: { c, r, e, ink, dim, strong in
            let f = Type.text(12.5), g = Type.text(11.5), y = CGContext.middle(f, r.midY), bad = e.kind == .crashed || e.kind == .memory || e.kind == .silent, box = CGRect(x: r.minX + 1, y: r.midY - 8, width: 16, height: 16)
            if e.bundle.isEmpty || e.kind == .crashed, !e.glyph.isEmpty { Glyph.draw(c, e.glyph, center: CGPoint(x: box.midX, y: box.midY), size: 12, bad && !strong ? P.critical : dim, .medium) } else { c.icon(bundle: e.bundle, glyph: e.glyph, in: box, ink: dim) }
            let w = c.text(e.title, f, ink, x: r.minX + 26, y: y, max: r.width - 32); if r.width - w > 90 { c.text(e.text, g, dim, x: r.minX + 34 + w, y: y, max: r.width - w - 42) } }, ascendingFirst: true),
        Column(id: "span", title: "Lasted", width: 74, cell: { Cell($0.span > 1 ? Fmt.duration($0.span) : "", .dim) }, key: { .number($0.span) }),
        Column(id: "when", title: "When", width: 128, cell: { Cell(Fmt.day($0.t), .dim) }, key: { .number($0.t) }),
    ], sort: "when") { $0.id }
    private lazy var what = Tabs(Resource.allCases.map(\.title), selected: 0) { [weak self] i in self?.resource = Resource(rawValue: i)!; self?.ask() }
    private lazy var range = Tabs(["Day", "Week", "Month"], selected: 0) { [weak self] i in self?.span = [86400, 604_800, 2_592_000][i]; self?.ask() }
    private var resource = Resource.cpu, span = 86400, asked = 0.0, since: Int?
    override var heading: String { since.map { let s = Fmt.date(Double($0)); return "Since " + (s.first?.isNumber == true ? s : s.prefix(1).lowercased() + s.dropFirst()) } ?? "" }
    private let gone = DataTable<Ended>([
        Column(id: "name", title: "Process", width: 220, minWidth: 130, align: .left, cell: { Cell($0.name) }, key: { .text($0.name.lowercased()) }, draw: { c, r, e, ink, dim, _ in
            let f = Type.text(12.5), y = CGContext.middle(f, r.midY); c.icon(bundle: e.bundle, glyph: e.glyph, in: CGRect(x: r.minX + 1, y: r.midY - 8, width: 16, height: 16), ink: dim); let w = c.text(e.name, f, ink, x: r.minX + 24, y: y, max: r.width - 30); if r.width - w > 70 { c.text(e.detail.isEmpty ? (e.group == e.name ? "" : e.group) : e.detail, Type.text(11.5), dim, x: r.minX + w + 32, y: y, max: r.width - w - 38) } }, ascendingFirst: true),
        Column(id: "ended", title: "Ended", width: 78, cell: { Cell(Fmt.time($0.ended), .dim) }, key: { .number($0.ended) }), Column(id: "ran", title: "Ran for", width: 76, cell: { Cell(Fmt.duration($0.ended - $0.started)) }, key: { .number($0.ended - $0.started) }),
        Column(id: "cpu", title: "CPU time", width: 78, cell: { Cell(Fmt.cpuTime($0.cpu)) }, key: { .number(Double($0.cpu)) }), Column(id: "peak", title: "Most memory", width: 88, cell: { Cell($0.peak > 0 ? Fmt.memory($0.peak) : "–") }, key: { .number(Double($0.peak)) }), Column(id: "disk", title: "Disk", width: 74, cell: { Cell(Fmt.storage($0.disk), $0.disk == 0 ? .faint : .normal) }, key: { .number(Double($0.disk)) }),
    ], sort: "ended") { Int64($0.pid) << 24 ^ Int64($0.ended * 100) }
    override var tools: [(NSView, CGFloat)] { [(range, range.fitting)] }
    override func build() { super.build(); canvas.add(what, key, chart, users, rule, which, note, log, gone); gone.isHidden = true; log.onSort = { [weak self] in self?.tick(force: true) }; log.emptyText = "Nothing to tell yet"; log.droppable = ["span"]; log.onOpen = { [weak self] e in self?.follow(e) }; log.menuFor = { [weak self] l in l.first.map { e in let m = NSMenu(); if !e.file.isEmpty { m.addItem(MenuItem("Open the Crash Report") { self?.follow(e) }) }; m.addItem(MenuItem("Copy") { Act.copy(l.map { "\(Fmt.date($0.t))  \($0.title). \($0.text)" }.joined(separator: "\n")) }); return m } }; users.none = "Fills in as the minutes are recorded"; gone.onSort = { [weak self] in self?.tick() }; gone.emptyText = "Nothing has ended since Engine Room opened"; gone.droppable = ["disk", "peak"] }
    override func restyle() { gone.restyle(); log.restyle() }
    /// A crash opens its report; anything still running opens beside the list.
    private func follow(_ e: Entry) {
        if !e.file.isEmpty { NSWorkspace.shared.open(URL(fileURLWithPath: e.file)); return }
        if !e.bundle.isEmpty, let g = Store.shared.groups.first(where: { $0.bundle == e.bundle }) { shell.inspect(g) }
    }
    override func arrange(_ w: CGFloat) -> CGFloat {
        let ch = (270 + clamp((bounds.height - 772) * 0.35, 0, 120)).rounded()
        place(what, -9, 2, what.fitting, 30); place(key, w - PastChart.axis - PastKey.width, 2, PastKey.width, 30); place(chart, 0, 42, w, ch); let y = 70 + ch, g: CGFloat = 34, side = clamp(w * 0.34, 280, 400), h = max(380, bounds.height - y - 26)
        place(users, 0, y, side, h); let x = side + g, tw = w - side - g; place(which, x - 9, y - 4, which.fitting, 29); place(note, x + which.fitting, y - 4, tw - which.fitting, 28); place(rule, x, y + 25, tw, 1)
        for t in [log, gone] as [NSView] { place(t, x, y + Head.height - 4, tw, h - Head.height) }; return y + h
    }
    override func opened() { ask() }
    private func ask() {
        asked = Store.shared.host.time; let r = resource, n = span; if chart.bounds.width < 1 { layoutSubtreeIfNeeded() }
        Archive.shared.ask(r, last: n, slots: max(120, Int(chart.bounds.width / 4))) { [weak self] a in
            guard let s = self, s.resource == r, s.span == n else { return }; s.chart.resource = r; s.key.resource = r; s.chart.waiting = false; s.chart.answer = a; s.since = a.since; s.shell.header.needsDisplay = true
            let most = a.totals.first?.sum ?? 1; s.users.side = a.seconds > 90 ? "over \(Fmt.duration(a.seconds)) of records" : ""
            s.users.items = a.totals.prefix(24).compactMap { t in Archive.shared.names[t.id].map { Bars.Item($0.name, HistoryPage.total(r, t.sum, a.seconds), share: Float(t.sum / max(most, 1e-9)), P.hue(r), icon: ($0.bundle, $0.glyph)) } }; s.needsLayout = true
        }
    }
    /// Amounts that add up over time are shown as totals; memory as an average.
    private static func total(_ r: Resource, _ sum: Double, _ all: Double) -> String {
        switch r {
        case .cpu: return Fmt.cpuTime(UInt64(max(sum / 100 * 1e9, 0)))
        case .gpu: return Fmt.cpuTime(UInt64(max(sum / 100 * 1e9, 0)))
        case .memory: return Fmt.memory(UInt64(max(sum / max(all, 1), 0)))
        case .energy: let wh = sum / 3600; return wh < 1 ? "\(Fmt.fix(wh * 1000, 0)) mWh" : "\(Fmt.fix(wh, 1)) Wh"
        case .disk, .network: return Fmt.storage(UInt64(max(sum, 0)))
        }
    }
    private var logged = -1
    override func tick() { tick(force: false) }
    private func tick(force: Bool) {
        let s = Store.shared; if s.host.time - asked > 60 { ask() }
        if gone.isHidden { let k = Lookout.shared; if force || logged != k.changes { logged = k.changes; let l = k.log; note.text = l.last.map { "since \(Fmt.day($0.t))" } ?? ""; log.show(log.sorted(l), glide: false) }; return }; logged = -1
        let l = (0..<s.ended.count).compactMap { s.ended[$0] }; note.text = l.isEmpty ? "" : l.count >= 400 ? "the last \(l.count)" : Fmt.plural(l.count, "process", "processes"); gone.show(gone.sorted(l), glide: false)
    }
}
