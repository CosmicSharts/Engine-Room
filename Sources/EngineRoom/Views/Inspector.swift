//  Inspector.swift
//  Everything about one process or app: what it is, what it is using, its files, connections and threads.

import AppKit
import EngineC
import Security

struct FileRow { let fd: Int32, name: String, size: Int64; var count = 1 }
struct ThreadRow { let id: UInt64, name: String, usage: Double, time: UInt64, state: String, priority: Int }

final class Inspector: Board {
    static let width: CGFloat = 348
    weak var shell: Shell?
    private(set) var entity: Entity?
    private let queue = DispatchQueue(label: "engine.inspect", qos: .userInitiated)
    private let close = PlateButton("", glyph: "xmark", style: .quiet), quit = PlateButton("Quit"), hold = PlateButton("Pause"), more = PlateButton("More", glyph: "chevron.down")
    private var tabs = Tabs([]), tabNames: [String] = [], tab = 0
    private let trace = TraceBoard(), detail = DetailText(), past = PastBoard()
    private lazy var files = DataTable<FileRow>([
        Column(id: "name", title: "File", width: 220, minWidth: 120, align: .left, cell: { Cell($0.name) }, key: { .text($0.name.lowercased()) }, draw: { c, r, f, ink, dim, _ in
            let face = Type.text(11.5), y = CGContext.middle(face, r.midY), path = f.name.hasPrefix("/"), n = path ? (f.name as NSString).lastPathComponent : f.name
            var x = r.minX + c.text(n, face, ink, x: r.minX, y: y, max: r.width - 6)
            if f.count > 1, r.maxX - x > 60 { x += 8 + c.text(path ? "\(f.count) times" : "\(f.count) of them", Type.text(11), ink, x: x + 8, y: y) }
            if path, r.maxX - x > 40 { c.text(((f.name as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath, Type.text(11), dim, x: x + 8, y: y, max: r.maxX - x - 14, middle: true) } }, ascendingFirst: true),
        Column(id: "size", title: "Size", width: 72, cell: { Cell($0.size >= 0 && $0.name.hasPrefix("/") ? Fmt.storage(UInt64($0.size)) : "", .dim) }, key: { .number(Double($0.size)) }),
    ], sort: "size") { Int64($0.fd) }
    private lazy var net = DataTable<Connection>(NetworkPage.columns(compact: true), sort: "rate") { Int64(bitPattern: $0.id) }
    private lazy var threads = DataTable<ThreadRow>([
        Column(id: "name", title: "Thread", width: 160, minWidth: 100, align: .left, cell: { Cell($0.name) }, key: { .text($0.name.lowercased()) }, ascendingFirst: true),
        Column(id: "cpu", title: "CPU %", width: 58, cell: { Cell(Fmt.percent(Float($0.usage)), $0.usage < 0.05 ? .faint : .normal) }, key: { .number($0.usage + Double($0.time) / 1e18) }, heat: { CGFloat(min($0.usage / 100, 1)) }, resource: .cpu),
        Column(id: "time", title: "CPU time", width: 76, cell: { Cell(Fmt.cpuTime($0.time), .dim) }, key: { .number(Double($0.time)) }),
    ], sort: "cpu") { Int64(bitPattern: $0.id) }
    private lazy var members = DataTable<Proc>([
        Column(id: "name", title: "Process", width: 170, minWidth: 100, align: .left, cell: { Cell($0.name) }, key: { .text($0.name.lowercased()) }, draw: { c, r, p, ink, dim, _ in
            let f = Type.text(12), y = CGContext.middle(f, r.midY), w = c.text(p.name, f, ink, x: r.minX, y: y, max: r.width - 6); if r.width - w > 30 { c.text(p.detail, Type.text(11), dim, x: r.minX + w + 7, y: y, max: r.width - w - 12) } }, ascendingFirst: true),
        Column(id: "cpu", title: "CPU", width: 58, cell: { Cell(Fmt.percent(Settings.cpuShare($0.steady.cpu)), $0.steady.cpu < 0.05 ? .faint : .normal) }, key: { .number(Double($0.steady.cpu)) }, heat: { CGFloat(sqrt(min($0.steady.cpu / 800, 1))) }, resource: .cpu),
        Column(id: "memory", title: "Memory", width: 74, cell: { Cell(Fmt.memory($0.memory)) }, key: { .number(Double($0.memory)) }),
    ], sort: "cpu") { Int64($0.id) }
    private var about = "", facts: [(String, String)] = [], loadedFor: Int32 = -1, busy = false
    private var contentTop: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        add(close, quit, hold, more, tabs, trace, detail, past)
        close.size = 10; close.setAccessibilityLabel("Close inspector"); close.onPress = { [weak self] in self?.shell?.inspect(nil) }
        quit.onPress = { [weak self] in if let e = self?.entity { Act.quit([e], from: self?.window) } }
        hold.onPress = { [weak self] in if let e = self?.entity { Act.pause([e], !Act.isPaused(e)); self?.buttons() } }
        more.onPress = { [weak self] in guard let s = self, let e = s.entity, let sh = s.shell, let m = Act.menu([e], shell: sh) else { return }; m.popUp(positioning: nil, at: CGPoint(x: 0, y: s.more.bounds.height + 4), in: s.more) }
        for t in [files, net, threads, members] as [NSView] { t.isHidden = true; addSubview(t) }
        files.emptyText = "No open files to show"; net.emptyText = "No connections"; threads.emptyText = "macOS keeps its threads private"
        files.onOpen = { f in if f.name.hasPrefix("/") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.name)]) } }
        files.menuFor = { l in let m = NSMenu(); if let f = l.first, f.name.hasPrefix("/") { m.addItem(MenuItem("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.name)]) }) }; m.addItem(MenuItem("Copy") { Act.copy(l.map(\.name).joined(separator: "\n")) }); return m }
        members.onOpen = { [weak self] p in self?.shell?.inspect(p) }
        files.onSort = { [weak self] in guard let t = self?.files else { return }; t.show(t.sorted(t.rows)) }; threads.onSort = { [weak self] in guard let t = self?.threads else { return }; t.show(t.sorted(t.rows)) }
        net.onSort = { [weak self] in self?.tick() }; members.onSort = { [weak self] in self?.tick() }
        files.rowHeight = 23; threads.rowHeight = 23; files.gutter = 8; threads.gutter = 8; net.gutter = 8; members.gutter = 8
    }
    required init?(coder: NSCoder) { fatalError() }

    /// An app with a single process is shown as that process.
    private func plain(_ e: Entity?) -> Entity? { if let g = e as? AppGroup, !g.isFolder, g.procs.count == 1 { return g.procs[0] }; return e }

    func show(_ e: Entity?) {
        let n = plain(e); if n === entity && n != nil { return }
        entity = n; trace.entity = n; loadedFor = -1; facts = []; guard let e = n else { return }
        let p = e as? Proc
        about = p?.who.about ?? (e as! AppGroup).lead?.who.about ?? ""
        if let g = e as? AppGroup, g.system { about = Inspector.family(g) }; if let g = e as? AppGroup, g.isFolder { about = "Everything at work in " + (g.path as NSString).abbreviatingWithTildeInPath + ", added up." }
        let was = tab < tabNames.count ? tabNames[tab] : "Now", kept = (e as? AppGroup)?.isFolder == true ? [] : ["Past"]
        tabNames = ["Now"] + kept + (p == nil ? ["Processes", "Network"] : ["Details", "Files", "Network", "Threads"]); tab = tabNames.firstIndex(of: was) ?? 0; past.show(kept.isEmpty ? "" : p?.group?.name ?? e.name, whole: p.map { $0.group.procs.count > 1 } ?? false)
        tabs.removeFromSuperview(); 
        tabs = Tabs(tabNames, selected: tab) { [weak self] i in self?.tab = i; self?.showTab() }; addSubview(tabs)
        buttons(); showTab(); load(); needsDisplay = true; needsLayout = true
    }
    private static func family(_ g: AppGroup) -> String {
        if g.key == "kernel" || g.procs.count == 1 { return g.lead?.who.about ?? "" }
        if g.name == Knowledge.widgets { return "Widgets, and the parts of apps that plug into other apps. They sleep until something shows them." }
        if g.name == Knowledge.other { return "The many small jobs macOS keeps running in the background. Most are idle most of the time." }
        let top = g.procs.max { $0.steady.cpu * 1e7 + Float($0.memory) < $1.steady.cpu * 1e7 + Float($1.memory) }; return top.map { $0.who.about.isEmpty ? "" : "\($0.name): \($0.who.about)" } ?? ""
    }
    private func buttons() {
        guard let e = entity else { return }; let ps = Act.procs([e])
        let may = Act.canQuit(e), mine = ps.contains { $0.isMine && $0.pid > 1 }; if quit.enabled != may { quit.enabled = may }; if hold.enabled != mine { hold.enabled = mine }; let word = Act.isPaused(e) ? "Resume" : "Pause"; if hold.label != word { hold.label = word }
    }
    /// Reads the details again after something about the process was changed.
    func reload() { buttons(); load() }
    private var tabName: String { tab < tabNames.count ? tabNames[tab] : "Now" }
    private func showTab() {
        let t = tabName; trace.isHidden = t != "Now"; past.isHidden = t != "Past"; detail.isHidden = t != "Details"; files.isHidden = t != "Files"; net.isHidden = t != "Network"; threads.isHidden = t != "Threads"; members.isHidden = t != "Processes"
        loadedFor = -1; needsLayout = true; tick()
    }
    func open(tab name: String) { if let i = tabNames.firstIndex(of: name) { tab = i; tabs.selected = i; showTab() } }

    // MARK: Reading details, off the main thread

    private func load() {
        guard let p = entity as? Proc else { return }; let who = p.who, raw = p.raw, name = p.name, pid = p.pid
        queue.async { [weak self] in
            let manual = who.about.isEmpty ? Knowledge.manual((who.path as NSString).lastPathComponent) ?? "" : who.about, sign = Inspector.signature(who.path), here = Inspector.folder(pid), background = er_is_background(pid)
            DispatchQueue.main.async { guard let s = self, let q = s.entity as? Proc, q === p else { return }
                if !manual.isEmpty { s.about = manual }
                let store = Store.shared; var f: [(String, String)] = []
                if !who.path.isEmpty { f.append(("Program", who.path)) }
                if who.args.count > 1 { f.append(("Started with", Namer.shorten(Namer.masked(who.args.dropFirst()).joined(separator: " "), 1500))) }
                if !here.isEmpty && here != "/" { f.append(("Working in", here)) }
                f.append(("Process ID", String(pid)))
                if let parent = store.procs[raw.ppid] { f.append(("Started by", "\(parent.name) (\(raw.ppid))")) }
                if who.responsible > 0, who.responsible != pid, who.responsible != raw.ppid, let r = store.procs[who.responsible] { f.append(("On behalf of", "\(r.name) (\(who.responsible))")) }
                f.append(("User", who.user)); f.append(("Started", Fmt.date(p.started))); if !sign.isEmpty { f.append(("Made by", sign)) }
                if !p.isZombie && pid > 0 { f.append(("Made for", p.isRosetta ? "Intel, translated by Rosetta" : "Apple silicon")) }
                if background > 0 { f.append(("Cores", background == 1 ? "Kept off the fast ones, by your choice or another program's" : "Keeps off the fast ones by itself")) }
                if raw.nice != 0 { f.append(("Priority", raw.nice > 0 ? "Lowered by \(raw.nice)" : "Raised by \(-raw.nice)")) }
                s.facts = f; s.detail.show(f); s.needsDisplay = true; s.needsLayout = true
                _ = name
            }
        }
    }
    static func folder(_ pid: Int32) -> String { var b = [CChar](repeating: 0, count: 2048); return er_proc_cwd(pid, &b, 2048) > 0 ? String(cString: b) : "" }
    static func signature(_ path: String) -> String {
        guard !path.isEmpty, !Guarded.contains(path) else { return "" }; var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let c = code, SecCodeCopySigningInformation(c, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess, let d = info as? [String: Any] else { return "Unknown, not signed" }
        if let certs = d[kSecCodeInfoCertificates as String] as? [SecCertificate], let f = certs.first, let s = SecCertificateCopySubjectSummary(f) as String? {
            if s.hasPrefix("Developer ID Application: ") { return s.dropFirst(26).split(separator: "(").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? s }
            if s == "Software Signing" { return "Apple" }; if s.hasPrefix("Apple Mac OS Application Signing") { return "App Store" }; return s
        }
        return d[kSecCodeInfoIdentifier as String] == nil ? "Unknown, not signed" : (d[kSecCodeInfoPlatformIdentifier as String] != nil ? "Apple" : "Signed on this Mac only")
    }

    func tick() {
        guard let e = entity else { return }
        buttons(); needsDisplay = true
        switch tabName {
        case "Now": trace.needsDisplay = true
        case "Past": past.tick()
        case "Processes": if let g = e as? AppGroup { members.show(members.sorted(g.procs)) }
        case "Network":
            let ids = Set(Act.procs([e]).map(\.pid)); net.show(net.sorted(NetworkPage.folded(Store.shared.connections.filter { ids.contains($0.pid) })))
        case "Files", "Threads":
            guard let p = e as? Proc, !busy, tabName == "Threads" || Store.shared.ticks % 3 == 0 || loadedFor != p.id else { return }
            busy = true; let pid = p.pid, id = p.id, wantFiles = tabName == "Files"
            queue.async { [weak self] in
                let f = wantFiles ? Inspector.files(pid) : [], t = wantFiles ? [] : self?.meter.read(pid) ?? []
                DispatchQueue.main.async { guard let s = self else { return }; s.busy = false; guard s.entity === p else { return }; s.loadedFor = id
                    if wantFiles { s.files.show(s.files.sorted(f), glide: false) } else { s.threads.show(s.threads.sorted(t)) } }
            }
        default: break
        }
    }
    static func files(_ pid: Int32) -> [FileRow] {
        let cap = 4096, b = UnsafeMutablePointer<er_fd>.allocate(capacity: cap); defer { b.deallocate() }
        let n = Int(er_proc_fds(pid, b, Int32(cap)))
        var at: [String: Int] = [:], out: [FileRow] = []
        for i in 0..<n {                                                         // dozens of nameless pipes and the same font opened five times need one line each
            let s = string(b[i].name), name = s.isEmpty ? "Unnamed" : s
            if let k = at[name] { out[k].count += 1 } else { at[name] = out.count; out.append(FileRow(fd: b[i].fd, name: name, size: b[i].size)) }
        }
        return out
    }
    /// What each thread used between two looks. The kernel has a figure of its own, but it is a slow average that trails
    /// the truth by seconds, so it only serves for the first look. Used on the inspector's queue alone.
    private final class ThreadMeter {
        private var pid: Int32 = 0, at: UInt64 = 0, was: [UInt64: UInt64] = [:]
        func read(_ p: Int32) -> [ThreadRow] {
            let cap = 2048, b = UnsafeMutablePointer<er_thread>.allocate(capacity: cap); defer { b.deallocate() }
            let n = Int(er_proc_threads(p, b, Int32(cap))), now = er_now_ns(), secs = Double(now - at) / 1e9, known = p == pid && secs > 0.2 && secs < 20, states = ["", "running", "stopped", "waiting", "uninterruptible", "halted"]
            var next: [UInt64: UInt64] = [:]; let rows = (0..<n).map { i in
                let t = b[i], name = string(t.name), time = t.user_ns + t.sys_ns, old = min(was[t.id] ?? 0, time); next[t.id] = time
                return ThreadRow(id: t.id, name: name.isEmpty ? "Thread \(i + 1)" : name, usage: known ? Double(time - old) / 1e7 / secs : Double(t.cpu_usage) / 10, time: time, state: states[clamp(Int(t.state), 0, 5)], priority: Int(t.priority))
            }
            pid = p; at = now; was = next; return rows
        }
    }
    private let meter = ThreadMeter()

    // MARK: Layout and paint

    private var aboutHeight: CGFloat { about.isEmpty ? 0 : Paragraph.height(about, Type.text(12), Inspector.width - 44, lines: 4) + 10 }
    override func layout() {
        super.layout(); let w = bounds.width
        close.frame = CGRect(x: w - 36, y: 14, width: 22, height: 22)
        var y: CGFloat = 78 + aboutHeight
        let bw = (w - 44 - 16) / 3; quit.frame = CGRect(x: 22, y: y, width: bw, height: 27); hold.frame = CGRect(x: 22 + bw + 8, y: y, width: bw, height: 27); more.frame = CGRect(x: 22 + 2 * (bw + 8), y: y, width: bw, height: 27); y += 38
        tabs.frame = CGRect(x: 13, y: y, width: w - 20, height: 30); y += 30; contentTop = y
        let r = CGRect(x: 22, y: y + 8, width: w - 36, height: max(0, bounds.height - y - 8))
        trace.frame = CGRect(x: 22, y: y + 14, width: w - 44, height: r.height - 6); past.frame = trace.frame; detail.frame = CGRect(x: 16, y: y + 10, width: w - 26, height: r.height - 4)
        for t in [files, net, threads, members] as [NSView] { t.frame = r }
    }
    override func restyle() { detail.show(facts); files.restyle(); net.restyle(); threads.restyle(); members.restyle() }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); if !Wall.ready { c.hair(y0: 0, y1: bounds.height, x: 0, P.rule) }; guard let e = entity else { return }
        c.icon(e, in: CGRect(x: 22, y: 20, width: 42, height: 42), ink: P.dim)
        let x: CGFloat = 76, gone = (e as? Proc).map { !$0.alive } ?? (e as? AppGroup)!.procs.isEmpty
        c.text(e.name, Type.din(19), P.ink, x: x, y: 38, max: bounds.width - x - 44, middle: true)
        var sub = gone ? "Has ended" : e.detail
        if !gone { if let p = e as? Proc { if p.isStopped { sub = "Paused" + (sub.isEmpty ? "" : ", " + sub) } else if sub.isEmpty { sub = "Process \(p.pid)" } } else if let g = e as? AppGroup { sub = Fmt.plural(g.procs.count, "process", "processes") } }
        let mute = gone ? nil : e.silentFor; if let t = mute { sub = "Not responding for \(Fmt.duration(max(t, 1)))" }
        c.text(sub, Type.text(12), gone || mute != nil ? P.critical : P.dim, x: x, y: 57, max: bounds.width - x - 20)
        if !about.isEmpty { c.paragraph(about, Type.text(12), P.dim, in: CGRect(x: 22, y: 76, width: bounds.width - 44, height: 80), lines: 4) }
        c.hair(x0: 0, x1: bounds.width, y: contentTop - 1, P.rule)
    }
}

/// Six small histories and the totals behind them.
final class TraceBoard: Board {
    weak var entity: Entity? { didSet { needsDisplay = true } }
    override var bleed: CGFloat { 10 }                                           // for the edges of the slots
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); guard let e = entity else { return }
        let gap: CGFloat = 20, w = (bounds.width - gap) / 2, h: CGFloat = 78, n = e.trace.count
        for r in Resource.allCases {
            let i = r.rawValue, x = CGFloat(i % 2) * (w + gap), y = CGFloat(i / 2) * h
            var peak: Float = 0; for k in 0..<n { peak = max(peak, e.trace.at(r, k)) }
            let least: Float = [10, 64e6, 5, 0.2, 200_000, 20_000][i]
            c.text(r.title, Type.text(11.5), P.dim, x: x, y: y + 13); c.text(Entity.format(r, e.value(r)), Type.din(16), P.ink, x: x + w, y: y + 14, .right)
            let box = CGRect(x: x, y: y + 22, width: w, height: 38), real = Panel.draw(c, .slot, box); c.saveGState(); if real { c.addPath(CGPath(roundedRect: box, cornerWidth: 3, cornerHeight: 3, transform: nil)); c.clip() }
            Plot.strip(c, box, count: n, step: max(0.75, w / CGFloat(Trace.length)), top: max(peak * 1.12, least), P.hue(r), real ? P.hue(r).alpha(P.dark ? 0.24 : 0.17) : P.area(r), baseline: !real, rich: real) { e.trace.at(r, $0) }; c.restoreGState()
        }
        var f: [(String, String)] = [("CPU time", Fmt.cpuTime(e.cpuTime))]
        if e.peak > 0 { f.append(("Most memory held", Fmt.memory(e.peak))) }
        if e.gpuTime > 0 { f.append(("GPU time", Fmt.cpuTime(e.gpuTime))) }
        f.append(("Read from disk", Fmt.storage(e.readTotal))); f.append(("Written to disk", Fmt.storage(e.writtenTotal)))
        if e.inTotal + e.outTotal > 0 { f.append(("Received", Fmt.storage(e.inTotal))); f.append(("Sent", Fmt.storage(e.outTotal))) }
        if e.threads > 0 { f.append(("Threads", Fmt.count(Int(e.threads)))) }
        if e.steady.cycles > 0.001 { f.append(("Instructions per cycle", Fmt.fix(Double(e.steady.instructions / e.steady.cycles), 2))) }
        if let s = e.fastShare, Store.shared.coreNames.count > 1 { f.append(("Time on \(Store.shared.coreNames[0].name) cores", Fmt.whole(s))) }
        if e.steady.wakeups >= 1 { f.append(("Wake-ups a second", Fmt.fix(Double(e.steady.wakeups), 0))) }
        if e.started.isFinite && e.started > 0 { f.append(("Running for", Fmt.duration(max(0, Store.shared.host.epoch - e.started)))) }
        var y = 3 * h + 6; let lf = Type.text(12), vf = Type.digits(12, .medium)
        c.hair(x0: 0, x1: bounds.width, y: y - 6, P.rule)
        for (l, v) in f { if y + 24 > bounds.height { break }; let b = CGContext.middle(lf, y + 12); c.text(l, lf, P.dim, x: 0, y: b); c.text(v, vf, P.ink, x: bounds.width, y: b, .right); c.hair(x0: 0, x1: bounds.width, y: y + 24, P.ruleSoft); y += 25 }
        if let p = e as? Proc, p.isEstimated, y + 34 < bounds.height { c.paragraph("macOS reports this process together with another one, so its share is estimated.", Type.text(11), P.faint, in: CGRect(x: 0, y: y + 4, width: bounds.width, height: 34), lines: 2) }
    }
}

/// Labels and values as text that can be selected and copied.
final class DetailText: NSView, NSLayoutManagerDelegate {
    private let scroll = NSScrollView(), text = NSTextView()
    override init(frame: NSRect) {
        super.init(frame: frame); text.isEditable = false; text.drawsBackground = false; text.textContainerInset = NSSize(width: 0, height: 2); text.isVerticallyResizable = true; text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true; text.layoutManager?.delegate = self; scroll.documentView = text; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay; scroll.drawsBackground = false; addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); scroll.frame = bounds; text.frame.size.width = bounds.width }
    /// Paths and commands break after a slash, a space or an equals sign, and nowhere else unless they must.
    func layoutManager(_ m: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt i: Int) -> Bool { i > 0 && i <= text.string.utf16.count && "/ =\n,".utf16.contains((text.string as NSString).character(at: i - 1)) }
    func show(_ f: [(String, String)]) {
        let out = NSMutableAttributedString(); let a = NSMutableParagraphStyle(), b = NSMutableParagraphStyle(); a.paragraphSpacingBefore = 9; b.lineSpacing = 1.5
        for (l, v) in f {
            out.append(NSAttributedString(string: l + "\n", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: P.dim.ns, .paragraphStyle: a]))
            let mono = ["Program", "Started with", "Working in"].contains(l)
            out.append(NSAttributedString(string: v + "\n", attributes: [.font: mono ? NSFont.monospacedSystemFont(ofSize: 11, weight: .regular) : NSFont.systemFont(ofSize: 12.5), .foregroundColor: P.ink.ns, .paragraphStyle: b]))
        }
        text.textStorage?.setAttributedString(out)
    }
}
