//  Processes.swift
//  Every process, as apps, as a flat list or as a family tree.

import AppKit
import EngineC

struct ProcRow { let e: Entity, depth: Int, open: Bool?, marked: Bool; var sum: Entity? = nil
    /// Whose figures the row gives: its own, or while a branch of the tree is closed, everything in it together.
    var shown: Entity { sum ?? e }
}

/// A process and all it has started, added up.
final class Branch: Entity {
    init(_ all: [Proc]) {
        super.init(); steady.v = all.reduce(SIMD16<Float>()) { $0 + $1.steady.v }; started = all[0].started; trace = Trace(cpuOf: all.map(\.trace))
        for p in all { memory &+= p.memory; peak &+= p.peak; cpuTime &+= p.cpuTime; gpuTime &+= p.gpuTime; readTotal &+= p.readTotal; writtenTotal &+= p.writtenTotal; inTotal &+= p.inTotal; outTotal &+= p.outTotal; threads += max(p.threads, 0); sockets += p.sockets }
    }
}

final class ProcessesPage: Page {
    enum Mode: Int { case apps, all, tree, folders }
    enum Scope: String, CaseIterable { case all = "Everything", mine = "Mine", system = "macOS", busy = "Busy now", disk = "Using the disk", network = "Using the network", gpu = "Using the GPU", intel = "Made for Intel", paused = "Paused", silent = "Not responding" }
    private(set) var table: DataTable<ProcRow>!
    private let search = SearchBox("Name, ID, user, :port or a path"), scopeButton = PlateButton("Everything", glyph: "line.3.horizontal.decrease")
    private lazy var modes = Tabs(["Apps", "All", "Tree", "Folders"], selected: Settings.processMode) { [weak self] i in Settings.processMode = i; self?.mode = Mode(rawValue: i)!; self?.rebuild(glide: false) }
    private let foot = FootBoard()
    private(set) var mode = Mode(rawValue: Settings.processMode) ?? .apps { didSet { Store.shared.wantsFolders = mode == .folders } }
    var scope = Scope.all { didSet { scopeButton.label = scope.rawValue; rebuild(glide: false) } }
    private var query = "", open = Set<Int32>(), shut = Set<Int32>(), held = false

    override var needs: Sampler.Needs { [.power] }
    override var tools: [(NSView, CGFloat)] { [(search, 236), (modes, modes.fitting), (scopeButton, 148)] }
    override var heading: String { "" }

    static func columns() -> [Column<ProcRow>] {
        func num(_ id: String, _ title: String, _ w: CGFloat, _ r: Resource? = nil, own: Bool = false, help: String = "", heat: ((Entity) -> Float)? = nil, total: (() -> String)? = nil, key: @escaping (Entity) -> Double, _ text: @escaping (Entity) -> String) -> Column<ProcRow> {
            Column(id: id, title: title, width: w, cell: { let v = text(own ? $0.e : $0.shown); return Cell(v, v == "0" || v == "0.0" || v == "–" ? .faint : .normal) }, key: { .number(key(own ? $0.e : $0.shown)) },
                   heat: heat.map { f in { CGFloat(sqrt(clamp(f($0.shown), 0, 1))) } }, resource: r, total: total, help: help)
        }
        func only(_ e: Entity) -> Proc? { e as? Proc ?? (e as? AppGroup).flatMap { $0.procs.count == 1 && !$0.isFolder ? $0.procs[0] : nil } }
        let s = Store.shared
        return [
            Column(id: "name", title: "Name", width: 320, minWidth: 210, align: .left, cell: { Cell($0.e.name + ($0.e.detail.isEmpty ? "" : ", " + $0.e.detail)) }, key: { .text($0.e.name.lowercased()) }, draw: drawName, ascendingFirst: true),
            Column(id: "trend", title: "Recent", width: 92, key: { .number(Double($0.e.trace.mean(.cpu, 60))) }, draw: { c, r, row, ink, _, strong in
                let e = row.shown; var peak: Float = 30; for i in 0..<min(e.trace.count, Int(r.width) - 12) { peak = max(peak, e.trace.at(.cpu, i)) }
                Plot.strip(c, CGRect(x: r.minX + 10, y: r.minY + 5, width: r.width - 14, height: r.height - 10), count: e.trace.count, step: 1, top: peak, strong ? ink : P.hue(.cpu), strong ? ink.alpha(0.25) : P.area(.cpu), width: 1) { e.trace.at(.cpu, $0) } }, help: "Processor use, each row on its own scale", grow: 100),
            num("cpu", "CPU", 78, .cpu, help: "Average over the last three looks. 100% is one core unless you chose otherwise in Settings.", heat: { $0.steady.cpu / 1000 }, total: { Fmt.percent(Settings.cpuShare(s.host.cpu * Float(s.coreCount))) + "%" }, key: { Double($0.steady.cpu) }) { Fmt.percent(Settings.cpuShare($0.steady.cpu)) },
            num("memory", "Memory", 86, .memory, help: "What the process would give back if it quit, the same figure Activity Monitor calls Memory", heat: { Float($0.memory) / Float(max(s.host.memory.total, 1)) }, total: { let m = s.host.memory; return m.total > 0 ? Fmt.memory(m.total - m.free - m.cached) : "" }, key: { Double($0.memory) }) { $0.memory == 0 ? "–" : Fmt.memory($0.memory) },
            num("gpu", "GPU", 66, .gpu, help: "Share of the graphics processor's time", heat: { $0.steady.gpu / 100 }, total: { Fmt.whole(s.host.gpu.utilization) }, key: { Double($0.steady.gpu) }) { Fmt.percent($0.steady.gpu) },
            num("energy", "Energy", 78, .energy, help: "Power drawn on the processor and graphics", heat: { $0.steady.watts / 40 }, total: { s.host.totalWatts.isFinite && s.host.totalWatts > 0 ? Fmt.watts(s.host.totalWatts) : "" }, key: { Double($0.steady.watts) }) { Fmt.watts($0.steady.watts) },
            num("disk", "Disk", 86, .disk, help: "Read and written together", heat: { $0.steady.disk / 1e9 }, total: { Fmt.rate(s.host.diskRead + s.host.diskWrite) }, key: { Double($0.steady.disk) }) { Fmt.rate($0.steady.disk) },
            num("net", "Network", 86, .network, help: "Received and sent together, leaving out traffic inside this Mac", heat: { $0.steady.net / 5e7 }, total: { Fmt.rate(s.host.netIn + s.host.netOut) }, key: { Double($0.steady.net) }) { Fmt.rate($0.steady.net) },
            num("time", "CPU time", 86, key: { Double($0.cpuTime) }) { Fmt.cpuTime($0.cpuTime) },
            num("age", "Running for", 86, key: { $0.started.isFinite ? -$0.started : 0 }) { $0.started > 0 && $0.started.isFinite ? Fmt.duration(max(0, s.host.epoch - $0.started)) : "–" },
            num("threads", "Threads", 64, key: { Double($0.threads) }) { $0.threads > 0 ? Fmt.count(Int($0.threads)) : "–" },
            num("peak", "Peak memory", 92, key: { Double($0.peak) }) { $0.peak == 0 ? "–" : Fmt.memory($0.peak) },
            num("gputime", "GPU time", 80, key: { Double($0.gpuTime) }) { $0.gpuTime == 0 ? "–" : Fmt.cpuTime($0.gpuTime) },
            num("reading", "Reading", 86, help: "From disk, right now", key: { Double($0.steady.diskRead) }) { Fmt.rate($0.steady.diskRead) },
            num("writing", "Writing", 86, help: "To disk, right now", key: { Double($0.steady.diskWrite) }) { Fmt.rate($0.steady.diskWrite) },
            num("read", "Total read", 86, key: { Double($0.readTotal) }) { Fmt.storage($0.readTotal) },
            num("written", "Total written", 90, key: { Double($0.writtenTotal) }) { Fmt.storage($0.writtenTotal) },
            num("in", "Total received", 96, key: { Double($0.inTotal) }) { $0.inTotal == 0 ? "–" : Fmt.storage($0.inTotal) },
            num("out", "Total sent", 86, key: { Double($0.outTotal) }) { $0.outTotal == 0 ? "–" : Fmt.storage($0.outTotal) },
            num("wakeups", "Wake-ups", 72, help: "Times a second it woke the processor. Many wake-ups drain a battery.", key: { Double($0.steady.wakeups) }) { $0.steady.wakeups < 0.5 ? "0" : Fmt.fix(Double($0.steady.wakeups), 0) },
            num("ipc", "Per cycle", 70, help: "Instructions finished per clock cycle. Low figures often mean waiting for memory.", key: { $0.steady.cycles > 0.001 ? Double($0.steady.instructions / $0.steady.cycles) : 0 }) { $0.steady.cycles > 0.001 ? Fmt.fix(Double($0.steady.instructions / $0.steady.cycles), 2) : "–" },
            num("fast", "On fast cores", 88, help: "How much of its processor time runs on the fastest kind of core", key: { Double($0.fastShare ?? -1) }) { $0.fastShare.map(Fmt.whole) ?? "–" },
            Column(id: "user", title: "User", width: 90, align: .left, cell: { Cell(only($0.e)?.who.user ?? "", .dim) }, key: { .text(only($0.e)?.who.user ?? "") }, ascendingFirst: true),
            num("pid", "ID", 62, own: true, help: "Process ID, or how many processes an app has", key: { only($0).map { Double($0.pid) } ?? 1e9 }) { only($0).map { String($0.pid) } ?? "" },
        ]
    }

    private static let toggle: CGFloat = 15
    /// Columns whose figures can be added up along a branch.
    private static let adds: Set<String> = ["trend", "cpu", "memory", "gpu", "energy", "disk", "net", "time", "threads", "peak", "gputime", "reading", "writing", "read", "written", "in", "out", "wakeups"]
    private static func drawName(_ c: CGContext, _ r: CGRect, _ row: ProcRow, _ ink: CGColor, _ dim: CGColor, _ strong: Bool) {
        var x = r.minX + 2 + CGFloat(row.depth) * 18; let e = row.e, mid = r.midY
        if let o = row.open {
            let p = CGMutablePath(); if o { p.move(to: CGPoint(x: x, y: mid - 2.5)); p.addLine(to: CGPoint(x: x + 8, y: mid - 2.5)); p.addLine(to: CGPoint(x: x + 4, y: mid + 3)) } else { p.move(to: CGPoint(x: x + 1.5, y: mid - 4)); p.addLine(to: CGPoint(x: x + 7, y: mid)); p.addLine(to: CGPoint(x: x + 1.5, y: mid + 4)) }
            p.closeSubpath(); c.addPath(p); c.setFillColor(dim); c.fillPath()
        }
        x += toggle; c.icon(e, in: CGRect(x: x, y: mid - 8.5, width: 17, height: 17), ink: dim); x += 24
        let f = Type.text(12.5, row.marked ? .semibold : .regular), y = CGContext.middle(f, mid), g = Type.text(11.5), right = r.maxX - 6
        var state = Lookout.shared.watches.isEmpty || !Lookout.shared.isWatching(e) ? "" : Lookout.shared.isWatching(e, .awake) ? "keeps the Mac awake" : "watched", tone = dim; if state.isEmpty, !Meters.shared.running.isEmpty, Meters.shared.of(e) != nil { state = "being measured" }
        let ps = (e as? AppGroup)?.procs ?? (e as? Proc).map { [$0] } ?? []
        if !ps.isEmpty { if ps.allSatisfy(\.isStopped) { state = "paused"; tone = strong ? ink : P.warning } else if e.silentFor != nil { state = "not responding"; tone = strong ? ink : P.critical } else if !state.isEmpty {} else if ps.allSatisfy(\.isSlowed) { state = "slowed" } else if ps.allSatisfy(\.isRosetta) { state = "Intel" } }
        let sw = state.isEmpty ? 0 : Ink.width(state, g) + 8
        x += c.text(e.name, f, ink, x: x, y: y, max: right - x - sw) + 7
        if let grp = e as? AppGroup, grp.procs.count > 1 { x += c.text(Fmt.count(grp.procs.count), Type.digits(11.5), dim, x: x, y: y) + 7 }
        if !state.isEmpty { c.text(state, g, tone, x: x, y: y); x += sw }
        let hold = Holders.shared.holds.isEmpty || ps.count != 1 ? nil : Holders.shared.holds[ps[0].pid]
        if let t = hold?.text ?? (e.detail.isEmpty ? nil : e.detail), right - x > 34 { c.text(t, g, dim, x: x, y: y, max: right - x) }
    }

    override func build() {
        let all = ProcessesPage.columns(), basic = ["name", "trend", "cpu", "memory", "gpu", "energy", "disk", "net", "pid"]
        table = DataTable(all, visible: Settings.columns ?? basic, sort: "cpu", id: { Int64($0.e.id) })
        table.droppable = ["trend", "pid", "net", "disk", "energy", "user", "threads", "age", "time"]; table.emptyText = "Nothing matches"; table.gutter = 12; table.isFaded = { [weak self] r in r.depth > 0 && (self?.mode == .apps || self?.mode == .folders) }
        table.onColumns = { Settings.columns = $0 }
        table.onSort = { [weak self] in self?.rebuild() }
        table.onSelect = { [weak self] l in guard let s = self else { return }; if l.count == 1 { if Settings.inspector { s.shell.inspect(l[0].e) } } else if l.isEmpty { s.shell.inspect(nil) }; s.foot.needsDisplay = true }
        table.onOpen = { [weak self] r in self?.shell.inspect(r.e) }
        table.onDelete = { [weak self] l in Act.quit(l.map(\.e), from: self?.window) }
        table.onExpand = { [weak self] r, on in self?.expand(r, on) }
        table.onType = { [weak self] s in guard let q = self?.search else { return }; q.text += s; q.window?.makeFirstResponder(q.field); q.field.currentEditor()?.selectedRange = NSRange(location: q.text.count, length: 0); q.onChange?(q.text) }
        table.menuFor = { [weak self] l in guard let s = self?.shell else { return nil }; return Act.menu(l.map(\.e), shell: s) }
        table.onClickAt = { [weak self] r, p, _ in guard let on = r.open, p.x < 4 + CGFloat(r.depth) * 18 + ProcessesPage.toggle else { return false }; self?.expand(r, !on); return true }
        search.onChange = { [weak self] q in self?.take(q); self?.rebuild(glide: false) }
        Holders.shared.onChange = { [weak self] in if self?.window != nil { self?.rebuild(glide: false) } }
        search.onDown = { [weak self] in guard let t = self?.table else { return }; t.window?.makeFirstResponder(t.table); if let f = t.rows.first, t.selection.isEmpty { t.select(Int64(f.e.id)); t.onSelect?([f]) } }
        scopeButton.onPress = { [weak self] in guard let s = self else { return }; let m = NSMenu(); for q in Scope.allCases { m.addItem(MenuItem(q.rawValue, state: s.scope == q) { s.scope = q }) }; m.popUp(positioning: nil, at: CGPoint(x: 0, y: s.scopeButton.bounds.height + 4), in: s.scopeButton) }
        foot.text = { [weak self] in self?.summary() ?? ("", "") }
        add(table, foot)
    }
    override func layout() { super.layout(); let m = ScrollPage.margin; table.frame = CGRect(x: m, y: 2, width: bounds.width - m - 14, height: bounds.height - 32); foot.frame = CGRect(x: m, y: bounds.height - 30, width: bounds.width - m * 2, height: 30) }
    override func restyle() { table?.restyle() }
    override func find() { search.focus() }
    override var chosen: [Entity] { table.selection.map(\.e) }
    override func opened() { Store.shared.wantsFolders = mode == .folders; window?.makeFirstResponder(table.table); rebuild(glide: false) }
    override func tick() { rebuild() }
    func look(for s: String) { search.text = s; take(s); rebuild(glide: false) }
    private func take(_ s: String) { query = s.lowercased().trimmingCharacters(in: .whitespaces); place = Holders.place(s); Holders.shared.ask(place) }
    /// Set when a path is being looked for: then whoever has something open there counts as well.
    private var place = ""
    func show(mode m: Mode) { mode = m; modes.selected = m.rawValue; rebuild(glide: false) }

    private func expand(_ r: ProcRow, _ on: Bool) {
        if !on, r.open != true {                                                 // the left arrow climbs to the parent
            guard r.depth > 0, let p = r.e as? Proc, let up: Entity = mode == .tree ? Store.shared.procs[p.raw.ppid] : mode == .folders ? p.folder : p.group else { return }
            table.select(Int64(up.id)); table.onSelect?(table.selection); return
        }
        if r.open == nil { return }
        if on { open.insert(r.e.id); shut.remove(r.e.id) } else { open.remove(r.e.id); shut.insert(r.e.id) }
        rebuild(glide: true, force: true)
    }

    // MARK: Building the rows

    private var portPids: Set<Int32>?
    private func matches(_ p: Proc) -> Bool {
        switch scope {
        case .all: break
        case .mine: if !p.isMine { return false }
        case .system: if ![.system, .kernel, .service].contains(p.who.kind) { return false }
        case .busy: if p.steady.cpu < 1 && p.steady.gpu < 0.5 && p.steady.disk < 100_000 { return false }
        case .disk: if p.steady.disk < 1000 { return false }
        case .network: if p.steady.net < 100 { return false }
        case .gpu: if p.steady.gpu < 0.05 { return false }
        case .intel: if !p.isRosetta { return false }
        case .paused: if !p.isStopped { return false }
        case .silent: if p.silentFor == nil { return false }
        }
        if query.isEmpty { return true }
        if let set = portPids { return set.contains(p.pid) }
        if !place.isEmpty, Holders.shared.holds[p.pid] != nil { return true }
        if query.contains("/") { return p.who.path.lowercased().contains(query) || p.who.folder.lowercased().contains(query) }
        return query.split(separator: " ").allSatisfy { p.hay.contains($0) }
    }
    private func order<T: Entity>(_ l: [T]) -> [T] {
        guard let k = table.sortKey else { return l }
        return DataTable<ProcRow>.order(l, { k(ProcRow(e: $0, depth: 0, open: nil, marked: false)) }, table.ascending) { Int64($0.id) }
    }
    private func rebuild(glide: Bool = true, force: Bool = false) {
        let s = Store.shared; portPids = nil; if place != Holders.shared.place || !place.isEmpty { Holders.shared.ask(place) }
        if query.hasPrefix(":"), let n = Int(query.dropFirst()) { portPids = Set(s.connections.filter { $0.lport == n || $0.rport == n }.map(\.pid)) }
        let plain = query.isEmpty && scope == .all; var rows: [ProcRow] = []; rows.reserveCapacity(s.list.count + 64)
        found = plain ? nil : s.list.filter(matches)
        switch mode {
        case .all: rows = order(found ?? s.list).map { ProcRow(e: $0, depth: 0, open: nil, marked: false) }
        case .apps, .folders:
            let whole = mode == .apps ? s.groups : s.folders; var kids: [Int32: [Proc]] = [:]; for p in found ?? [] { if let g = mode == .apps ? p.group : p.folder { kids[g.id, default: []].append(p) } }
            let shown = plain ? whole : whole.filter { kids[$0.id] != nil }
            for g in order(shown) {
                let several = g.procs.count > 1 || mode == .folders, k = plain ? g.procs : kids[g.id]!, partial = !plain && k.count < g.procs.count
                let on = open.contains(g.id) || (partial && k.count <= 12 && !shut.contains(g.id)); rows.append(ProcRow(e: g, depth: 0, open: several ? on : nil, marked: false))
                if several && on { for p in order(k) { rows.append(ProcRow(e: p, depth: 1, open: nil, marked: false)) } }
            }
        case .tree:
            var kids: [Int32: [Proc]] = [:], keep: Set<Int32>?
            for p in s.list where p.pid != p.raw.ppid { kids[p.raw.ppid, default: []].append(p) }
            let hits = Set((found ?? []).map(\.id))
            if let l = found { var k = Set<Int32>(); for p in l { var q: Proc? = p, guard_ = 0; while let x = q, k.insert(x.pid).inserted, guard_ < 64 { q = x.pid == x.raw.ppid ? nil : s.procs[x.raw.ppid]; guard_ += 1 } }; keep = k }
            // A branch is as busy as everything in it, so that whatever is working hard comes to the top along with its parents.
            let adds = ProcessesPage.adds.contains(table.sortID), key = table.sortKey; var sums: [Int32: Double] = [:]
            func children(_ p: Proc) -> [Proc] { p.pid == 0 ? [] : (kids[p.pid] ?? []).filter { keep?.contains($0.pid) ?? true } }
            func total(_ p: Proc) -> Double {
                if let v = sums[p.pid] { return v }; var v = 0.0; if case .number(let n)? = key?(ProcRow(e: p, depth: 0, open: nil, marked: false)) { v = n }
                sums[p.pid] = v; for q in children(p) { v += total(q) }; sums[p.pid] = v; return v
            }
            func ranked(_ l: [Proc]) -> [Proc] { adds ? DataTable<Proc>.order(l, { .number(total($0)) }, table.ascending) { Int64($0.id) } : order(l) }
            func all(_ p: Proc) -> [Proc] { var out = [p], i = 0; while i < out.count { out += children(out[i]); i += 1 }; return out }
            func walk(_ p: Proc, _ d: Int) {
                if let k = keep, !k.contains(p.pid) { return }
                let c = children(p), on = !shut.contains(p.id)
                rows.append(ProcRow(e: p, depth: min(d, 12), open: c.isEmpty ? nil : on, marked: hits.contains(p.id), sum: on || c.isEmpty ? nil : Branch(all(p)))); if on { for q in ranked(c) { walk(q, d + 1) } }
            }
            for p in ranked(s.list.filter { $0.pid <= 1 || s.procs[$0.raw.ppid] == nil }) { walk(p, 0) }
        }
        // Rows stay put while someone is aiming at one. New figures still appear.
        held = false
        if !force, glide, table.isBeingAimedAt, !table.rows.isEmpty {
            var at: [Int32: ProcRow] = [:]; for r in rows { at[r.e.id] = r }
            var kept: [ProcRow] = [], used = Set<Int32>(); for r in table.rows { if let n = at[r.e.id] { kept.append(n); used.insert(r.e.id) } }
            if used.count < rows.count { kept.append(contentsOf: rows.filter { !used.contains($0.e.id) }) }
            rows = kept; held = true
        }
        table.show(rows, glide: glide); foot.needsDisplay = true
    }
    /// What the search or the filter picked out; nil when everything is on show.
    private var found: [Proc]?
    private func summary() -> (String, String) {
        let s = Store.shared, sel = table.selection.map(\.e)
        let left = sel.count > 1 ? "\(sel.count) selected: CPU \(Fmt.percent(Settings.cpuShare(sel.reduce(0) { $0 + $1.steady.cpu })))%, memory \(Fmt.memory(sel.reduce(0) { $0 + $1.memory })), energy \(Fmt.watts(sel.reduce(0) { $0 + $1.steady.watts }))"
            : !place.isEmpty ? !Holders.shared.known ? "Asking every program what it has open" : found!.isEmpty ? "No program of yours is using \((place as NSString).lastPathComponent)" : "\(Fmt.plural(found!.count, "process uses", "processes use")) \((place as NSString).lastPathComponent). Programs of other users can use it without being seen here."
            : found != nil ? found!.isEmpty ? "" : "\(Fmt.plural(found!.count, "process", "processes")) found, using \(Fmt.percent(Settings.cpuShare(found!.reduce(0) { $0 + $1.steady.cpu })))% CPU and \(Fmt.memory(found!.reduce(0) { $0 + $1.memory })) of memory together"
            : mode == .folders ? "\(Fmt.plural(s.folders.reduce(0) { $0 + $1.procs.count }, "process", "processes")) at work in \(Fmt.plural(s.folders.count, "folder")). Apps, and what macOS runs for itself, are under Apps."
            : "\(Fmt.plural(s.list.count, "process", "processes")) in \(Fmt.plural(s.groups.count, "app or service", "apps and services")), \(Fmt.count(s.host.threads)) threads"
        return (left, held ? "Order held while you point" :  (mode == .apps || mode == .folders) && table.rows.contains { $0.open == false } ? "Arrow keys open and close \(mode == .apps ? "an app" : "a folder")" : "")
    }
}

/// The quiet line under a table.
final class FootBoard: Board {
    var text: () -> (String, String) = { ("", "") }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); c.hair(x0: 0, x1: bounds.width, y: 0, P.rule); let (l, r) = text(), f = Type.digits(11.5); let w = c.text(l, f, P.dim, x: 0, y: CGContext.middle(f, bounds.midY), max: bounds.width)
        if bounds.width - w - 24 > Ink.width(r, f) { c.text(r, f, P.faint, x: bounds.width, y: CGContext.middle(f, bounds.midY), .right) }
    }
}
