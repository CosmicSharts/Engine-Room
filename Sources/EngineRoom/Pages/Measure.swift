//  Measure.swift
//  What a piece of work costs from start to finish, and how one run compares with another.

import AppKit

final class MeasurePage: Page {
    private(set) var table: DataTable<Bill>!
    private let begin = PlateButton("Measure…", glyph: "stopwatch"), card = BillCard(), foot = FootBoard()
    private var shown = -1, most = 1.0
    override var tools: [(NSView, CGFloat)] { [(begin, 118)] }
    override var heading: String { "What a piece of work costs, from start to finish" }

    override func build() {
        func num(_ id: String, _ t: String, _ w: CGFloat, _ help: String = "", _ key: @escaping (Bill) -> Double, _ text: @escaping (Bill) -> String) -> Column<Bill> { Column(id: id, title: t, width: w, cell: { let s = text($0); return Cell(s, key($0) > 0 ? .normal : .faint) }, key: { .number(key($0)) }, help: help) }
        table = DataTable<Bill>([
            Column(id: "what", title: "What was measured", width: 310, minWidth: 190, align: .left, cell: { Cell($0.title + ($0.note.isEmpty ? "" : ", " + $0.name)) }, key: { .text($0.title.lowercased()) }, draw: { c, r, b, ink, dim, strong in
                let f = Type.text(12.5), g = Type.text(11.5), y = CGContext.middle(f, r.midY), on = MeasurePage.meter(b); var x = r.minX + 4; c.icon(bundle: b.bundle, glyph: b.glyph, in: CGRect(x: x, y: r.midY - 9, width: 18, height: 18), ink: dim); x += 27
                x += c.text(b.title, f, ink, x: x, y: y, max: r.maxX - x - (on == nil ? 6 : on!.waiting ? 128 : 76)) + 8
                if let on { if !on.waiting { Glyph.draw(c, "circle.fill", center: CGPoint(x: x + 4, y: r.midY), size: 7, strong ? ink : P.good); x += 13 }; c.text(on.waiting ? "waiting for it to start" : "counting", g, dim, x: x, y: y) } else if r.maxX - x > 40 { c.text(b.note.isEmpty ? b.detail : b.name, g, dim, x: x, y: y, max: r.maxX - x - 8) } }, ascendingFirst: true),
            Column(id: "when", title: "Began", width: 108, align: .left, cell: { Cell(MeasurePage.meter($0)?.waiting == true ? "–" : Fmt.day($0.from), .dim) }, key: { .number($0.from) }),
            num("took", "Took", 74, "From start to finish", { $0.seconds }) { Fmt.cpuTime(UInt64(max($0.seconds, 0) * 1e9)) },
            num("cpu", "CPU time", 82, "Processor time on all cores together", { $0.cpu }) { Fmt.cpuTime(UInt64(max($0.cpu, 0) * 1e9)) },
            num("cores", "Cores", 58, "How many cores it kept busy on average", { $0.cores }) { Fmt.fix($0.cores, 1) },
            num("gpu", "GPU time", 78, "", { $0.gpu }) { $0.gpu < 0.05 ? "0" : Fmt.cpuTime(UInt64($0.gpu * 1e9)) },
            Column(id: "energy", title: "Energy", width: 150, minWidth: 80, cell: { Cell(Fmt.energy($0.joules)) }, key: { .number($0.joules) }, draw: { [weak self] c, r, b, ink, _, _ in if b.seconds == 0 { return }
                let f = Type.digits(12); c.text(Fmt.energy(b.joules), f, ink, x: r.maxX - 10, y: CGContext.middle(f, r.midY), .right); let w = r.width - 88; if w > 24 { Panel.groove(c, x: r.minX + 10, y: r.midY - 1.5, width: w, share: CGFloat(b.joules / max(self?.most ?? 1, 1e-6)), P.hue(.energy)) } }, help: "On the processor and graphics. For the whole Mac everything it draws."),
            num("peak", "Most memory", 92, "The most it held at one time", { $0.peak }) { $0.peak > 0 ? Fmt.memory(UInt64($0.peak)) : "–" },
            num("disk", "Disk", 78, "Read and written together", { $0.read + $0.written }) { Fmt.storage(UInt64($0.read + $0.written)) },
            num("net", "Network", 78, "Received and sent together", { $0.received + $0.sent }) { Fmt.storage(UInt64($0.received + $0.sent)) },
        ], sort: "when") { $0.id }
        table.rowHeight = 32; table.gutter = 12; table.droppable = ["cores", "net", "disk", "gpu", "peak"]; table.emptyText = "What you measure is kept here, so that one run can be compared with another"
        table.onSort = { [weak self] in self?.show() }; table.onSelect = { [weak self] _ in self?.sync() }; table.onDelete = { [weak self] l in self?.remove(l) }; table.onOpen = { [weak self] b in self?.follow(b) }
        table.menuFor = { [weak self] l in
            guard let s = self, let b = l.first else { return nil }; let m = NSMenu(), one = l.count == 1, on = MeasurePage.meter(b); m.autoenablesItems = false
            if let on { m.addItem(MenuItem(on.waiting ? "Stop Waiting" : "Stop Measuring") { Meters.shared.stop(on) }) } else if one {
                let now = s.again(b); m.addItem(MenuItem("Measure Again", enabled: now?.next == false) { now?.go() }); if b.kind != .mac { m.addItem(MenuItem("Measure Its Next Run", enabled: Meters.shared.awaited(b) == nil) { s.wait(b) }) }
            }
            m.addItem(MenuItem("Inspect", key: "i", enabled: one && s.entity(b) != nil) { s.follow(b) }); m.addItem(.separator()); m.addItem(MenuItem("Name It…", enabled: one && on == nil) { s.rename(b) }); m.addItem(MenuItem(one ? "Copy" : "Copy as a Table") { Act.copy(BillCard.table(l)) }); m.addItem(.separator())
            m.addItem(MenuItem("Remove…", key: "\u{8}", enabled: l.contains { MeasurePage.meter($0) == nil }) { s.remove(l) }); return m
        }
        begin.onPress = { [weak self] in guard let s = self else { return }; let m = s.choices(); m.popUp(positioning: nil, at: CGPoint(x: 0, y: s.begin.bounds.height + 4), in: s.begin) }
        card.stop.onPress = { [weak self] in if let s = self, let b = s.card.bills.first, let m = MeasurePage.meter(b) { Meters.shared.stop(m) } }
        card.again.onPress = { [weak self] in if let s = self, let b = s.card.bills.first { s.again(b)?.go() } }
        card.name.onPress = { [weak self] in if let s = self, let b = s.card.bills.first { s.rename(b) } }; card.copy.onPress = { [weak self] in if let l = self?.card.bills { Act.copy(l.count == 1 ? BillCard.describe(l[0]) : BillCard.table(l)) } }
        foot.text = { let l = Meters.shared.all; return (l.isEmpty ? "" : Fmt.plural(l.count, "measurement"), l.count > 1 ? "Choose two to compare them" : "") }
        add(card, table, foot)
    }
    /// What can be measured: the whole Mac, and whatever is busiest now.
    private func choices() -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false; m.addItem(MenuItem("The Whole Mac", state: Meters.shared.of(nil) != nil) { [weak self] in self?.start(nil) }); m.addItem(.separator())
        for g in Store.shared.top(.cpu, 30).filter({ !$0.system }).prefix(10) { let e: Entity = g.procs.count == 1 && g.lead?.who.kind != .app ? g.procs[0] : g, i = MenuItem(g.name, state: Meters.shared.of(e) != nil) { [weak self] in self?.start(e) }; if !g.bundle.isEmpty, let p = Icons.shared.image(g.bundle, 17) { i.image = NSImage(cgImage: p, size: NSSize(width: 16, height: 16)) }; m.addItem(i) }
        // Folders are only gathered while somebody wants them
        let s = Store.shared, had = s.needsFolders; s.needsFolders = true; let busy = s.folders.filter { !$0.procs.isEmpty }.sorted { $0.now.cpu > $1.now.cpu }.prefix(10); if !busy.isEmpty {
            let k = NSMenuItem(title: "A Project Folder", action: nil, keyEquivalent: ""), sub = NSMenu(); sub.autoenablesItems = false; for g in busy { sub.addItem(MenuItem(g.name + (g.detail.isEmpty ? "" : ", in " + g.detail), state: Meters.shared.of(g) != nil) { [weak self] in self?.start(g) }) }; k.submenu = sub; m.addItem(.separator()); m.addItem(k)
        }
        s.needsFolders = had; m.addItem(MenuItem("A Program That Has Yet to Start…") { [weak self] in self?.askForName() }); m.addItem(MenuItem("Another Process…") { [weak self] in self?.shell.open(.processes); self?.shell.processes.find() }); return m
    }
    private func start(_ e: Entity?) { let m = Meters.shared.measure(e); show(); choose(m.bill.id) }
    static func meter(_ b: Bill) -> Meter? { Meters.shared.running.first { $0.bill.id == b.id } }
    /// Whatever goes by that name now.
    private func entity(_ b: Bill) -> Entity? {
        if let e = MeasurePage.meter(b)?.e { return e }; let s = Store.shared
        switch b.kind { case .mac: return nil; case .app: return s.groups.first { $0.name == b.name }; case .folder: return s.folders.first { $0.path == b.place }; case .process: return s.list.filter { $0.name == b.name }.max { $0.steady.cpu < $1.steady.cpu } }
    }
    /// What measuring it once more would do: count it now, or wait until it runs again (`next`). Nil when that is happening already.
    private func again(_ b: Bill) -> (next: Bool, go: () -> Void)? {
        if b.kind == .mac { return Meters.shared.of(nil) == nil ? (false, { [weak self] in self?.start(nil) }) : nil }
        if let e = entity(b) { return Meters.shared.of(e) == nil ? (false, { [weak self] in self?.start(e) }) : nil }; return Meters.shared.awaited(b) == nil ? (true, { [weak self] in self?.wait(b) }) : nil
    }
    private func wait(_ b: Bill) { let m = Meters.shared.expect(b); choose(m.bill.id) }
    private func askForName() {
        guard let w = window else { return }; let a = NSAlert(), t = NSTextField(frame: CGRect(x: 0, y: 0, width: 260, height: 24)); a.messageText = "Which program?"
        a.informativeText = "Its name as Processes shows it, such as “ffmpeg” or “render.py”. Counting begins by itself when it next starts, and leaves out nothing from its first moment on."; t.placeholderString = "Name"; a.accessoryView = t; a.addButton(withTitle: "Wait for It"); a.addButton(withTitle: "Cancel"); a.window.initialFirstResponder = t
        a.beginSheetModal(for: w) { [weak self] r in let n = t.stringValue.trimmingCharacters(in: .whitespacesAndNewlines); if r == .alertFirstButtonReturn, !n.isEmpty { self?.wait(Bill(id: 0, kind: .process, name: n, glyph: "terminal")) } }
    }
    private func follow(_ b: Bill) { if let e = entity(b) { shell.inspect(e) } }
    private func rename(_ b: Bill) {
        guard let w = window, MeasurePage.meter(b) == nil else { return }; let a = NSAlert(), t = NSTextField(frame: CGRect(x: 0, y: 0, width: 260, height: 24)); a.messageText = "Name this measurement"; a.informativeText = "To tell it from others, such as “256 samples” or “with the new cable”."; t.stringValue = b.note; t.placeholderString = b.name; a.accessoryView = t; a.addButton(withTitle: "Name It"); a.addButton(withTitle: "Cancel"); a.window.initialFirstResponder = t
        a.beginSheetModal(for: w) { [weak self] r in if r == .alertFirstButtonReturn { Meters.shared.rename(b.id, t.stringValue); self?.show() } }
    }
    private func remove(_ l: [Bill]) {
        let l = l.filter { MeasurePage.meter($0) == nil }; guard !l.isEmpty, let w = window else { NSSound.beep(); return }; let a = NSAlert(); a.messageText = l.count == 1 ? "Remove the measurement of \(l[0].title)?" : "Remove these \(l.count) measurements?"; a.informativeText = "It cannot be brought back."; if l.count > 1 { a.informativeText = "They cannot be brought back." }
        a.addButton(withTitle: "Remove").hasDestructiveAction = true; a.addButton(withTitle: "Cancel"); a.beginSheetModal(for: w) { [weak self] r in if r == .alertFirstButtonReturn { Meters.shared.remove(l.map(\.id)); self?.show() } }
    }
    func choose(_ id: Int64) { show(); table.select(id); sync() }
    private func sync() {
        let ids = table.selection.map(\.id), l = Meters.shared.all.filter { ids.contains($0.id) }; let one = l.count == 1 ? l[0] : nil, m = one.flatMap(MeasurePage.meter), more = m == nil ? one.flatMap(again) : nil
        card.again.label = more?.next == true ? "Measure its next run" : "Measure again"; card.set(l.count > 2 ? [] : l, live: m != nil, waiting: m?.waiting == true, many: l.count, again: more != nil)
    }
    private func show() {
        let l = Meters.shared.all; most = l.map(\.joules).max() ?? 1; table.show(table.sorted(l), glide: false); if table.selection.isEmpty, let b = table.rows.first(where: { MeasurePage.meter($0) != nil }) ?? table.rows.first { table.select(b.id, reveal: false) }; foot.needsDisplay = true; sync()
    }
    override func layout() { super.layout(); let m = ScrollPage.margin, h = BillCard.height; card.frame = CGRect(x: m, y: 4, width: bounds.width - m * 2, height: h); let y = h + 20; table.frame = CGRect(x: m, y: y, width: bounds.width - m - 14, height: max(60, bounds.height - 32 - y)); foot.frame = CGRect(x: m, y: bounds.height - 30, width: bounds.width - m * 2, height: 30) }
    override func restyle() { table?.restyle() }
    override var chosen: [Entity] { table.selection.compactMap(entity) }
    override func opened() { window?.makeFirstResponder(table.table); shown = -1 }
    override func tick() { if Meters.shared.running.isEmpty && shown == Meters.shared.changes { return }; shown = Meters.shared.changes; show() }
}

/// One measurement in full, or two side by side.
final class BillCard: Board {
    static let height: CGFloat = 230
    let stop = PlateButton("Stop", glyph: "stop.fill"), again = PlateButton("Measure again", glyph: "arrow.clockwise", style: .quiet), name = PlateButton("Name it…", glyph: "pencil", style: .quiet), copy = PlateButton("Copy", glyph: "doc.on.doc", style: .quiet)
    private(set) var bills: [Bill] = []
    private var live = false, waiting = false, many = 0, free: CGFloat = 0
    override var bleed: CGFloat { 10 }
    override init(frame: NSRect) { super.init(frame: frame); for b in [stop, again, name, copy] { b.size = 12; b.isHidden = true; addSubview(b) } }
    required init?(coder: NSCoder) { fatalError() }
    func set(_ l: [Bill], live on: Bool, waiting w: Bool, many n: Int, again a: Bool) {
        func state() -> [CGFloat] { [stop, again, name, copy].map { $0.isHidden ? 0 : $0.fitting } }; let was = state(); bills = l.sorted { $0.from < $1.from }; live = on; waiting = w; many = n; stop.isHidden = !on; again.isHidden = !a; name.isHidden = l.count != 1 || on; copy.isHidden = l.isEmpty || on
        if was != state() || again.frame.width != again.fitting { needsLayout = true }; needsDisplay = true
    }
    override func layout() { super.layout(); var x = bounds.width - 12; for b in [stop, copy, name, again] where !b.isHidden { x -= b.fitting; b.frame = CGRect(x: x, y: 11, width: b.fitting, height: 26); x -= 6 }; free = x; needsDisplay = true }

    static func clock(_ s: Double) -> String { let t = Int(max(s, 0)); return t < 3600 ? String(format: "%d:%02d", t / 60, t % 60) : String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) }
    /// A length of time as a counter shows it: once it is over, tenths and hundredths for what took less than a minute.
    static func reading(_ s: Double, live: Bool = false) -> (String, String) { live || s >= 59.95 ? (clock(s), "") : s < 0.005 ? ("0", "s") : (Fmt.fix(s, s < 9.95 ? 2 : 1), "s") }
    static func brief(_ s: Double) -> String { let (a, u) = reading(s); return u.isEmpty ? a : a + " " + u }
    static func facts(_ b: Bill) -> [(String, String)] {
        var l: [(String, String)] = []; if b.peak > 0 { l.append(("Most memory", Fmt.memory(UInt64(b.peak)))) }; if b.read > 0 { l.append(("Read", Fmt.storage(UInt64(b.read)))) }; if b.written > 0 { l.append(("Written", Fmt.storage(UInt64(b.written)))) }
        if b.received > 0 { l.append(("Received", Fmt.storage(UInt64(b.received)))) }; if b.sent > 0 { l.append(("Sent", Fmt.storage(UInt64(b.sent)))) }; if b.asleep > 0 { l.append(("Asleep for", Fmt.duration(b.asleep))) }; return l
    }
    static func about(_ b: Bill) -> String { switch b.kind { case .process: "with everything it starts"; case .app: "with all its helpers"; case .folder: "everything at work in it"; case .mac: "everything that runs on it" } }
    static func when(_ b: Bill, live: Bool) -> String { live ? "since \(Fmt.time(b.from))" : "\(Fmt.day(b.from)) to \(Fmt.shortTime(b.to))" + (b.cut ? ", when Engine Room was closed" : "") }
    static func describe(_ b: Bill) -> String { ([b.title + (b.note.isEmpty ? "" : " (\(b.name))"), when(b, live: false), "Took: \(brief(b.seconds))", "Processor time: \(brief(b.cpu)), \(Fmt.fix(b.cores, 1)) cores on average", "Graphics time: \(brief(b.gpu))", "Energy: \(Fmt.energy(b.joules)), \(Fmt.watts(Float(b.watts))) on average"] + facts(b).map { "\($0.0): \($0.1)" } + b.parts.prefix(4).map { "\($0.name): \(Fmt.energy($0.joules))" }).joined(separator: "\n") }
    /// For a spreadsheet: plain numbers in fixed units.
    static func table(_ l: [Bill]) -> String {
        func n(_ v: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f", v) }; let f = ISO8601DateFormatter()
        return (["Name\tNote\tBegan\tSeconds\tProcessor seconds\tGraphics seconds\tEnergy Wh\tMost memory MB\tRead MB\tWritten MB\tReceived MB\tSent MB"] + l.map { b in [b.name, b.note, f.string(from: Date(timeIntervalSince1970: b.from)), n(b.seconds), n(b.cpu), n(b.gpu), n(b.joules / 3600, 3), n(b.peak / 1_048_576), n(b.read / 1e6), n(b.written / 1e6), n(b.received / 1e6), n(b.sent / 1e6)].joined(separator: "\t") }).joined(separator: "\n")
    }

    override func paint(_ c: CGContext) {
        if !Panel.draw(c, .key, bounds) { c.fill(bounds.insetBy(dx: 0.5, dy: 0.5), radius: 5, P.plate); c.stroke(bounds.insetBy(dx: 0.5, dy: 0.5), radius: 5, P.rule) }
        if bills.count == 2 { both(c); return }; let b = bills.first, t = Type.text(12)
        if let b {
            c.icon(bundle: b.bundle, glyph: b.glyph, in: CGRect(x: 18, y: 12, width: 24, height: 24), ink: P.dim); let f = Type.din(19), w = c.text(b.title, f, P.ink, x: 53, y: CGContext.middle(f, 24), max: max(80, free - 60)), s = waiting ? "" : (b.note.isEmpty ? "" : b.name + ", ") + BillCard.about(b)
            if free - 66 - w > 60 { c.text(s, t, P.dim, x: 64 + w, y: CGContext.middle(f, 24), max: free - 72 - w) }
        } else { let f = Type.din(19); c.text(many > 2 ? "\(many) measurements" : "Nothing measured yet", f, P.ink, x: 20, y: CGContext.middle(f, 24)) }
        // Four counters
        let g: CGFloat = 16, w = floor((bounds.width - 40 - 3 * g) / 4), (e, unit) = Fmt.energyParts(b?.joules ?? 0), q = waiting ? nil : b, (t1, u1) = BillCard.reading(q?.seconds ?? 0, live: live), (t2, u2) = BillCard.reading(q?.cpu ?? 0, live: live), (t3, u3) = BillCard.reading(q?.gpu ?? 0, live: live)
        let l: [(String, String, String, String)] = [("Time", t1, u1, q.map { BillCard.when($0, live: live) } ?? ""), ("Processor time", t2, u2, q.map { "\(Fmt.fix($0.cores, 1)) cores on average" } ?? ""),
            ("Graphics time", t3, u3, q.map { $0.seen > 0 ? "busy \(Fmt.whole(Float(100 * $0.gpu / $0.seen))) of the time" : "" } ?? ""), ("Energy", e, unit, q.map { "\(Fmt.watts(Float($0.watts))) on average" } ?? "")]
        for (i, k) in l.enumerated() {
            let r = CGRect(x: 20 + CGFloat(i) * (w + g), y: 66, width: w, height: 40), f = Type.din(26), u = Type.text(13); c.text(k.0, t, P.dim, x: r.minX, y: 57)
            c.text(k.3, Type.text(11.5), P.dim, x: r.minX, y: 124, max: w); if Counter.draw(c, k.1, k.2, in: r, idle: q == nil) { continue }; if !Panel.draw(c, .slot, r) { c.fill(r, radius: 3, P.ground) }
            var x = r.maxX - 12; if !k.2.isEmpty { x -= Ink.width(k.2, u); c.text(k.2, u, P.dim, x: x, y: CGContext.middle(f, r.midY)); x -= 6 }; c.text(k.1, f, q == nil ? P.faint : P.ink, x: x, y: CGContext.middle(f, r.midY), .right)
        }
        if waiting, let b { c.paragraph(b.kind == .folder ? "Waiting for something to start in this folder. Counting begins by itself then." : "Waiting for \(b.name) to start. Counting begins by itself then, and leaves out nothing from its first moment on.", t, P.dim, in: CGRect(x: 20, y: 146, width: min(640, bounds.width - 40), height: 60), lines: 3); return }
        guard let b else { c.paragraph(many > 2 ? "Choose one to see it in full, or two to compare them." : "Press Measure and choose what to count, or right-click anything in Processes. Everything it uses is counted until the work ends or you stop it. For something that has yet to start, choose that, and it is counted from its first moment.", t, P.dim, in: CGRect(x: 20, y: 146, width: min(640, bounds.width - 40), height: 60), lines: 3); return }
        var x: CGFloat = 20; let v = Type.din(17); for (i, k) in BillCard.facts(b).enumerated() { let n = max(Ink.width(k.0, t), Ink.width(k.1, v)); if x + n > bounds.width - 14 { break }; if i > 0 { c.hair(y0: 137, y1: 169, x: x - 13, P.rule) }; c.text(k.0, t, P.dim, x: x, y: 146); c.text(k.1, v, P.ink, x: x, y: 166); x += ceil(n) + 26 }
        // Power over time, and on the whole Mac whose it was
        let shares = b.kind == .mac ? Array(b.parts.prefix(3)) : [], sum = max(b.parts.reduce(0) { $0 + $1.joules }, 1e-9), side: CGFloat = shares.isEmpty ? 0 : min(270, bounds.width * 0.3), r = CGRect(x: 104, y: 179, width: bounds.width - 124 - side, height: 38); let top = max(b.trace.max() ?? 0, 1)
        c.text("Power", t, P.dim, x: 20, y: 194); c.text("up to \(Fmt.watts(top))", Type.text(11.5), P.dim, x: 20, y: 211, max: 80); strip(c, r, b, top, b.trace.count)
        for (i, p) in shares.enumerated() { let y = 184 + CGFloat(i) * 15, q = Type.text(11.5), x = r.maxX + 22; c.icon(bundle: p.bundle, glyph: p.glyph, in: CGRect(x: x, y: y - 6, width: 12, height: 12), ink: P.dim); c.text(p.name, q, P.ink, x: x + 19, y: CGContext.middle(q, y), max: side - 84); c.text(Fmt.whole(Float(100 * p.joules / sum)), Type.digits(11.5), P.dim, x: bounds.width - 20, y: CGContext.middle(q, y), .right) }
    }
    private func strip(_ c: CGContext, _ r: CGRect, _ b: Bill, _ top: Float, _ slots: Int) {
        let real = Panel.draw(c, .slot, r); if !real { c.fill(r, radius: 3, P.ground) }; let n = b.trace.count; guard n > 1 else { return }; c.saveGState(); c.addPath(CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil)); c.clip()
        let w = r.width * CGFloat(n) / CGFloat(max(slots, n)), q = CGRect(x: r.minX, y: r.minY, width: w, height: r.height); Plot.strip(c, q, count: n, step: w / CGFloat(n - 1), top: top * 1.12, P.hue(.energy), real ? P.hue(.energy).alpha(P.dark ? 0.24 : 0.17) : P.area(.energy), baseline: !real, rich: real) { b.trace[n - 1 - $0] }; c.restoreGState()
    }
    /// Two of them: the later one against the earlier.
    private func both(_ c: CGContext) {
        let a = bills[0], b = bills[1], t = Type.text(12), v = Type.din(17), f = Type.din(19), same = a.title == b.title, tight = bounds.width < 900
        c.text("\(b.title), against \(same ? "an earlier run" : a.title)", f, P.ink, x: 20, y: CGContext.middle(f, 24), max: free - 40)
        let cols: [(String, (Bill) -> Double, (Bill) -> String)] = [("Time", { $0.seconds }, { BillCard.brief($0.seconds) }), (tight ? "CPU time" : "Processor time", { $0.cpu }, { BillCard.brief($0.cpu) }), (tight ? "GPU time" : "Graphics time", { $0.gpu }, { BillCard.brief($0.gpu) }), ("Energy", { $0.joules }, { Fmt.energy($0.joules) }), (tight ? "Memory" : "Most memory", { $0.peak }, { Fmt.memory(UInt64($0.peak)) }), ("Disk", { $0.read + $0.written }, { Fmt.storage(UInt64($0.read + $0.written)) }), ("Network", { $0.received + $0.sent }, { Fmt.storage(UInt64($0.received + $0.sent)) })]
        let lead: CGFloat = min(190, bounds.width * 0.2), w = (bounds.width - 40 - lead) / CGFloat(cols.count), y: [CGFloat] = [58, 84, 110, 138]
        for (q, k) in [(a, 1), (b, 2)] { c.icon(bundle: q.bundle, glyph: q.glyph, in: CGRect(x: 20, y: y[k] - 12, width: 14, height: 14), ink: P.dim); c.text(same ? Fmt.day(q.from) : q.title, Type.text(12.5), P.ink, x: 41, y: y[k], max: lead - 30) }; c.text("Change", t, P.dim, x: 41, y: y[3]); c.hair(x0: 20, x1: bounds.width - 20, y: 119, P.rule)
        for (i, k) in cols.enumerated() {
            let x = 20 + lead + CGFloat(i + 1) * w, p = k.1(a), q = k.1(b), d = p > 0 ? (q - p) / p : 0; c.text(k.0, t, P.dim, x: x, y: y[0], .right, max: w - 8); c.text(k.2(a), v, P.dim, x: x, y: y[1], .right, max: w - 8); c.text(k.2(b), v, P.ink, x: x, y: y[2], .right, max: w - 8)
            let s = p <= 0 || q <= 0 && p <= 0 ? "" : abs(d) < 0.005 ? "the same" : d > 9 ? "\(Fmt.fix(q / p, 0)) times" : "\(Fmt.fix(abs(d) * 100, 0))% \(d < 0 ? "less" : "more")"; c.text(s, Type.text(12, .medium), d < -0.005 ? P.good : P.ink, x: x, y: y[3], .right, max: w - 6)
        }
        // Both on one scale of time and power, so a shorter run is shorter here too
        let top = max(a.trace.max() ?? 0, b.trace.max() ?? 0, 1), long = max(a.step * Double(a.trace.count), b.step * Double(b.trace.count))
        for (q, k) in [(a, 0), (b, 1)] { let r = CGRect(x: 20 + lead, y: 154 + CGFloat(k) * 33, width: bounds.width - 40 - lead, height: 28); c.text(k == 0 ? "Power" : "up to \(Fmt.watts(top))", k == 0 ? t : Type.text(11.5), P.dim, x: 41, y: r.midY + 4); strip(c, r, q, top, Int((long / q.step).rounded(.up))) }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { bills.map(BillCard.describe).joined(separator: ", against ") }
    override func accessibilityChildren() -> [Any]? { [stop, again, name, copy].filter { !$0.isHidden } }
}
