//  Startup.swift
//  What starts by itself: when, how often it has, what it has cost since you logged in, and whether it still can.

import AppKit
import EngineC

final class StartupPage: Page {
    private var table: DataTable<Job>!
    private let foot = FootBoard(), card = JobCard(), search = SearchBox("Name, app or program"), turn = PlateButton("Turn off…"), run = PlateButton("Run now…")
    private var query = "", jobs: [Job] = [], looks: [Int64: [(t: Double, cpu: UInt64)]] = [:], most: UInt64 = 1, settled = false
    override var tools: [(NSView, CGFloat)] { [(run, 88), (turn, 108), (search, 190)] }
    override var heading: String { let t = jobs.reduce(UInt64(0)) { $0 + ($1.home == .system ? 0 : $1.used.cpu_ns) }; return t == 0 ? "" : "\(Fmt.duration(Double(t) / 1e9)) of processor time since you logged in" }
    override func build() {
        func mark(_ n: Job.Now) -> (String, CGColor) { switch n { case .running: ("circle.fill", P.good); case .waiting: ("circle", P.dim); case .failed: ("exclamationmark.triangle.fill", P.warning); case .gone: ("questionmark.circle", P.warning); case .off: ("minus.circle", P.dim); case .absent: ("circle.dotted", P.dim) } }
        table = DataTable<Job>([
            Column(id: "name", title: "Name", width: 330, minWidth: 210, align: .left, cell: { Cell($0.name + ($0.detail.isEmpty ? "" : ", " + $0.detail)) }, key: { .text($0.name.lowercased()) }, draw: { c, r, j, ink, dim, _ in
                let f = Type.text(12.5), y = CGContext.middle(f, r.midY); var x = r.minX + 4; c.icon(bundle: j.bundle, glyph: j.glyph, in: CGRect(x: x, y: r.midY - 9, width: 18, height: 18), ink: dim); x += 27
                x += c.text(j.name, f, ink, x: x, y: y, max: r.maxX - x - 6) + 8; if r.maxX - x > 40 { c.text(j.detail, Type.text(11.5), dim, x: x, y: y, max: r.maxX - x - 8) } }, ascendingFirst: true),
            Column(id: "when", title: "Starts", width: 210, minWidth: 110, align: .left, cell: { Cell($0.starts, $0.now == .off || $0.now == .absent ? .dim : .normal) }, key: { .number($0.when.order) }, help: "When it starts by itself", ascendingFirst: true),
            Column(id: "now", title: "Now", width: 140, align: .left, cell: { Cell($0.state) }, key: { .number(Double($0.now.rawValue)) }, draw: { c, r, j, ink, dim, strong in
                let f = Type.text(12), (g, col) = mark(j.now); Glyph.draw(c, g, center: CGPoint(x: r.minX + 17, y: r.midY), size: j.now == .running ? 7.5 : 10.5, strong ? ink : col, .medium); c.text(j.state, f, [.running, .failed, .gone].contains(j.now) ? ink : dim, x: r.minX + 30, y: CGContext.middle(f, r.midY), max: r.width - 32) }, ascendingFirst: true),
            Column(id: "runs", title: "Times", width: 64, cell: { Cell($0.runs > 0 ? Fmt.count($0.runs) : "") }, key: { .number(Double($0.runs)) }, help: "How often it has started since you logged in"),
            Column(id: "cpu", title: "CPU", width: 60, cell: { Cell($0.pid > 0 ? Fmt.percent(Settings.cpuShare($0.cpu)) : "") }, key: { .number(Double($0.cpu)) }, help: "What it uses now, with everything it started"),
            Column(id: "time", title: "CPU time", width: 176, minWidth: 90, cell: { Cell($0.used.cpu_ns > 0 ? Fmt.cpuTime($0.used.cpu_ns) : "") }, key: { .number(Double($0.used.cpu_ns)) }, draw: { [weak self] c, r, j, ink, _, _ in
                guard j.used.cpu_ns > 0 else { return }; let f = Type.digits(12); c.text(Fmt.cpuTime(j.used.cpu_ns), f, ink, x: r.maxX - 10, y: CGContext.middle(f, r.midY), .right); let w = r.width - 88
                if w > 30 { Panel.groove(c, x: r.minX + 14, y: r.midY - 1.5, width: w, share: CGFloat(Double(j.used.cpu_ns) / Double(max(self?.most ?? 1, 1))), P.hue(.cpu)) } }, help: "Since you logged in, all its runs and everything it started"),
            Column(id: "memory", title: "Memory", width: 78, cell: { Cell($0.pid > 0 && $0.used.footprint > 0 ? Fmt.memory($0.used.footprint) : "") }, key: { .number(Double($0.used.footprint)) }),
            Column(id: "home", title: "Set up in", width: 118, align: .left, cell: { Cell($0.home.words, .dim) }, key: { .number(Double($0.home.rawValue)) }, ascendingFirst: true),
        ], sort: "time") { $0.id }
        table.rowHeight = 32; table.droppable = ["home", "memory", "runs", "cpu"]; table.gutter = 12; table.emptyText = "Asking macOS…"
        table.onSort = { [weak self] in self?.show() }; table.onSelect = { [weak self] _ in self?.sync() }; table.onOpen = { [weak self] j in self?.inspect(j) }; table.onDelete = { [weak self] l in if let j = l.first { self?.turn(j) } }
        table.menuFor = { [weak self] l in
            guard let j = l.first, let s = self else { return nil }; let m = NSMenu(); m.autoenablesItems = false
            m.addItem(MenuItem("Inspect", key: "i", enabled: j.proc != nil) { s.inspect(j) }); m.addItem(MenuItem("Show in Finder", enabled: !j.file.isEmpty) { s.reveal(j) }); m.addItem(MenuItem("Open Its Log", enabled: !j.logs.isEmpty) { s.log(j) }); m.addItem(.separator())
            m.addItem(MenuItem("Run Now…", enabled: Act.canRun(j)) { Act.run(j, from: s.window) }); m.addItem(j.home == .login ? MenuItem("Open Login Items…") { LoginItems.open() } : MenuItem(j.off ? "Turn On" : "Turn Off…", enabled: Act.canTurn(j)) { s.turn(j) }); m.addItem(.separator())
            m.addItem(MenuItem("Copy Its Command", enabled: j.home != .login) { Act.copy(j.command) }); m.addItem(MenuItem("Copy Details") { Act.copy(JobCard.describe(j)) }); return m
        }
        turn.onPress = { [weak self] in if let s = self, let j = s.table.selection.first { s.turn(j) } }; run.onPress = { [weak self] in if let s = self, let j = s.table.selection.first { Act.run(j, from: s.window) } }
        card.show.onPress = { [weak self] in if let j = self?.card.job { self?.reveal(j) } }; card.log.onPress = { [weak self] in if let j = self?.card.job { self?.log(j) } }; card.look.onPress = { [weak self] in if let j = self?.card.job { self?.inspect(j) } }
        search.onChange = { [weak self] q in self?.query = Finds.plain(q); self?.show() }; search.onDown = { [weak self] in self?.window?.makeFirstResponder(self?.table.table) }
        foot.text = { [weak self] in let l = self?.jobs ?? [], n = l.filter { $0.home == .login }.count, r = l.filter { $0.pid > 0 }.count; return (l.isEmpty ? "" : "\(Fmt.plural(l.count - n, "job")) and \(Fmt.plural(n, "app")) that open\(n == 1 ? "s" : "") at login, \(r) running", "Figures count every run since you logged in, and all it started") }
        add(table, card, foot); Jobs.shared.onChange.append { [weak self] in if self?.superview != nil { self?.tick() } }; sync()
    }
    private func turn(_ j: Job) { if j.home == .login { LoginItems.open() } else { Act.turn(j, from: window) } }
    private func inspect(_ j: Job) { if let p = j.proc { shell.inspect(p.group.map { $0.procs.count > 1 && $0.lead === p ? $0 as Entity : p } ?? p) } }
    private func reveal(_ j: Job) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: j.file)]) }
    private func log(_ j: Job) { if let l = j.logs.first { NSWorkspace.shared.open(URL(fileURLWithPath: l)) } }
    private func sync() {
        let j = table.selection.first.flatMap { s in jobs.first { $0.id == s.id } }; card.job = j; run.enabled = j.map(Act.canRun) ?? false
        turn.label = j?.home == .login ? "Login Items…" : j?.off == true ? "Turn on" : "Turn off…"; turn.enabled = j.map { Act.canTurn($0) || $0.home == .login } ?? false
    }
    /// Goes to one of them, for the box that finds anything.
    func choose(_ id: Int64) { search.text = ""; query = ""; settled = true; show(); table.select(id); sync() }
    override func layout() { super.layout(); let m = ScrollPage.margin, h = JobCard.height, room = bounds.height - 32 - h - 14; table.frame = CGRect(x: m, y: 2, width: bounds.width - m - 14, height: 27 + floor((room - 27) / 32) * 32); card.frame = CGRect(x: m, y: bounds.height - 30 - h - 6, width: bounds.width - m * 2, height: h); foot.frame = CGRect(x: m, y: bounds.height - 30, width: bounds.width - m * 2, height: 30) }
    override func restyle() { table?.restyle() }
    override func find() { search.focus() }
    override var chosen: [Entity] { table.selection.compactMap(\.proc) }
    override func opened() { window?.makeFirstResponder(table.table); Jobs.shared.refresh() }
    override func tick() {
        Jobs.shared.refresh(); let t = CACurrentMediaTime(); jobs = Jobs.shared.list
        for i in jobs.indices where jobs[i].group != 0 {
            _ = er_read_job(jobs[i].group, &jobs[i].used); let id = jobs[i].id; var l = looks[id] ?? []; if l.last.map({ t - $0.t > 0.3 }) ?? true { l.append((t, jobs[i].used.cpu_ns)); if l.count > 4 { l.removeFirst() }; looks[id] = l }
            if let a = l.first, let b = l.last, b.t - a.t > 0.2, b.cpu >= a.cpu { jobs[i].cpu = Float(Double(b.cpu - a.cpu) / 1e9 / (b.t - a.t) * 100) }
            if jobs[i].home == .login, let p = jobs[i].proc { jobs[i].bundle = p.bundle; if !p.glyph.isEmpty { jobs[i].glyph = p.glyph } }                   // some have no picture of their own
        }
        most = jobs.map(\.used.cpu_ns).max() ?? 1; show()
    }
    private func show() {
        let q = query.split(separator: " ").map(String.init); table.emptyText = !Jobs.shared.known ? "Asking macOS…" : q.isEmpty ? "Nothing starts by itself" : "Nothing goes by that name"
        table.show(table.sorted(jobs.filter { j in q.allSatisfy { w in [j.name, j.detail, j.label, j.command, j.home.words, j.state].contains { Finds.plain($0).contains(w) } } }))
        if !settled, Jobs.shared.known, table.selection.isEmpty, let j = table.rows.first { settled = true; table.select(j.id, reveal: false) }                 // something to look at from the start
        foot.needsDisplay = true; sync()
    }
}

/// The chosen job: what it runs, when next, how it went and what it has cost.
final class JobCard: Board {
    static let height: CGFloat = 138
    let show = PlateButton("Show in Finder", glyph: "folder", style: .quiet), log = PlateButton("Open its log", glyph: "doc.text", style: .quiet), look = PlateButton("Inspect", glyph: "sidebar.right", style: .quiet)
    var job: Job? { didSet { show.isHidden = job?.file.isEmpty ?? true; log.isHidden = job?.logs.isEmpty ?? true; look.isHidden = job?.proc == nil; if job?.id != oldValue?.id || show.isHidden != was { was = show.isHidden; needsLayout = true }; needsDisplay = true } }
    private var was = true
    override var bleed: CGFloat { 10 }
    override init(frame: NSRect) { super.init(frame: frame); for b in [show, log, look] { b.size = 12; b.isHidden = true; addSubview(b) } }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); var x = bounds.width - 12; for b in [show, log, look] where !b.isHidden { x -= b.fitting; b.frame = CGRect(x: x, y: 11, width: b.fitting, height: 26); x -= 6 }; free = x; needsDisplay = true }
    private var free: CGFloat = 0
    /// What there is to say about it, in the order that matters.
    static func facts(_ j: Job) -> [(String, String)] {
        var l: [(String, String)] = []; let u = j.used
        if !j.off && j.loaded && j.home != .login { if let n = j.when.next() { l.append(("Next", ahead(n))) } else if j.when.every > 0 && !j.when.always { l.append(("Next", "within \(Fmt.duration(j.when.every))")) } }
        if j.runs > 0 && j.home != .login { l.append(("Started", j.runs == 1 ? "once" : "\(Fmt.count(j.runs)) times")) }
        if j.home != .login && (j.runs > 1 || j.pid == 0) && j.runs > 0 { l.append(("Last time", j.code != 0 ? "error \(j.code)" : j.signal != 0 ? "stopped, signal \(j.signal)" : "all well")) }
        if u.cpu_ns > 0 { l.append(("CPU time", Fmt.cpuTime(u.cpu_ns))); if j.runs > 9 { l.append(("Each run", Fmt.cpuTime(u.cpu_ns / UInt64(j.runs)))) } }
        if u.started > 0 { l.append(("Processes", "\(Fmt.count(Int(u.started))) in all")) }; if u.disk_read > 0 { l.append(("Read", Fmt.storage(u.disk_read))) }; if u.disk_written > 0 { l.append(("Written", Fmt.storage(u.disk_written))) }
        if u.energy_nj > 0 { let w = Double(u.energy_nj) / 3.6e12; l.append(("Energy", w < 0.995 ? "\(Fmt.fix(w * 1000, 0)) mWh" : "\(Fmt.fix(w, w < 10 ? 1 : 0)) Wh")) }; if u.gpu_ns > 1_000_000 { l.append(("GPU time", Fmt.cpuTime(u.gpu_ns))) }; return l
    }
    static func ahead(_ d: Date) -> String { let c = Calendar.current, t = Fmt.shortTime(d.timeIntervalSince1970); return c.isDateInToday(d) ? "today, \(t)" : c.isDateInTomorrow(d) ? "tomorrow, \(t)" : Fmt.day(d.timeIntervalSince1970) }
    static func describe(_ j: Job) -> String { ([j.name + (j.detail.isEmpty ? "" : " (\(j.detail))"), "\(j.label), \(j.home.words.lowercased())", "Starts: \(j.starts)", "Now: \(j.state)", j.command] + facts(j).map { "\($0.0): \($0.1)" } + (j.file.isEmpty ? [] : [j.file]) + j.logs.map { "Log: " + $0 }).filter { !$0.isEmpty }.joined(separator: "\n") }
    override func paint(_ c: CGContext) {
        if !Panel.draw(c, .key, bounds) { c.fill(bounds.insetBy(dx: 0.5, dy: 0.5), radius: 5, P.plate); c.stroke(bounds.insetBy(dx: 0.5, dy: 0.5), radius: 5, P.rule) }
        guard let j = job else { let f = Type.text(13); c.text(Jobs.shared.known ? "Choose one to see what it runs, when it runs next and what it has used." : "", f, P.dim, x: bounds.midX, y: CGContext.middle(f, bounds.midY), .center); return }
        c.icon(bundle: j.bundle, glyph: j.glyph, in: CGRect(x: 18, y: 12, width: 24, height: 24), ink: P.dim); let f = Type.din(19), w = c.text(j.name, f, P.ink, x: 53, y: CGContext.middle(f, 24), max: max(80, free - 60)), t = Type.text(12), note = j.home == .login ? "opens when you log in" : j.label
        if free - 66 - w > 60 { c.text(note, t, P.dim, x: 64 + w, y: CGContext.middle(f, 24), max: free - 72 - w, middle: true) }
        let s = CGRect(x: 16, y: 45, width: bounds.width - 32, height: 29), m = Type.mono(11.5); if !Panel.draw(c, .slot, s) { c.fill(s, radius: 3, P.ground) }; c.text(j.home == .login ? j.file.replacingOccurrences(of: NSHomeDirectory(), with: "~") : j.command, m, P.ink, x: s.minX + 11, y: CGContext.middle(m, s.midY), max: s.width - 22, middle: true)
        let l = JobCard.facts(j), v = Type.din(17); var x: CGFloat = 20
        for (i, k) in l.enumerated() { let n = max(Ink.width(k.0, t), Ink.width(k.1, v)); if x + n > bounds.width - 14 { break }; if i > 0 { c.hair(y0: 86, y1: 124, x: x - 13, P.rule) }; c.text(k.0, t, P.dim, x: x, y: 97); c.text(k.1, v, P.ink, x: x, y: 119); x += ceil(n) + 26 }
        if l.isEmpty { c.text(j.state + (j.now == .absent ? ". macOS has not been given this job, or it was switched off in System Settings." : "."), t, P.dim, x: 20, y: 108, max: bounds.width - 40) }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { job.map(JobCard.describe) }
}
