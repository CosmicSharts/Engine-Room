//  Shell.swift
//  The window: sidebar, page header, page and inspector.

import AppKit
import EngineC

enum PageID: Int, CaseIterable {
    case overview, processes, cpu, memory, gpu, energy, disk, network, ports, history, startup, measure
    var title: String { ["Overview", "Processes", "CPU", "Memory", "GPU", "Energy", "Disk", "Network", "Ports", "History", "Startup", "Measure"][rawValue] }
    /// The digit that opens it together with Command. There are ten of those, and more pages.
    var key: String { rawValue < 10 ? String((rawValue + 1) % 10) : "" }
    var resource: Resource? { switch self { case .cpu: .cpu; case .memory: .memory; case .gpu: .gpu; case .energy: .energy; case .disk: .disk; case .network: .network; default: nil } }
    static func of(_ r: Resource) -> PageID { [.cpu, .memory, .gpu, .energy, .disk, .network][r.rawValue] }
}

class Page: Board {
    unowned let shell: Shell
    required init(_ s: Shell) { shell = s; super.init(frame: .zero); build() }
    required init?(coder: NSCoder) { fatalError() }
    /// Extra readings this page needs while it is on screen.
    var needs: Sampler.Needs { [] }
    /// Controls shown at the right of the header, with their widths.
    var tools: [(NSView, CGFloat)] { [] }
    var heading: String { "" }
    func build() {}
    func opened() {}
    func tick() {}
    func find() { shell.open(.processes); shell.processes.find() }
    /// What the Process menu acts on.
    var chosen: [Entity] { shell.inspected.map { [$0] } ?? [] }
    override var isHolder: Bool { true }
}

/// A page that fits itself to the window as far as it can, and scrolls beyond that. Subclasses place their parts for a given
/// width and report the height; `slack` tells the parts that can stretch how much taller or shorter than usual to be.
class ScrollPage: Page {
    let canvas = Board(); private(set) var scroller: Scroller!
    static let margin: CGFloat = 26
    private(set) var slack: CGFloat = 0
    private var measuring = false, fitted: CGFloat = 0
    /// How much height the page can give up before it has to scroll, and how much more it can use.
    var give: ClosedRange<CGFloat> { 0...0 }
    /// Changes when a list on the page grows or shrinks, so that the rest can move along.
    var shape: CGFloat { 0 }
    func refit() { if shape != fitted { fitted = shape; needsLayout = true } }
    override func build() { scroller = Scroller(canvas); addSubview(scroller) }
    func arrange(_ width: CGFloat) -> CGFloat { 0 }
    override func layout() {
        super.layout(); scroller.frame = bounds
        let w = bounds.width - ScrollPage.margin * 2; if w < 100 { return }
        slack = 0; fitted = shape
        if give.lowerBound < give.upperBound { measuring = true; let room = bounds.height - arrange(w) - 24; measuring = false; slack = room < give.lowerBound ? 0 : min(room, give.upperBound) }
        let h = arrange(w); canvas.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(h + 24, bounds.height)); canvas.layoutSubtreeIfNeeded(); scroller.wake()
    }
    func place(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { if measuring { return }; v.frame = CGRect(x: (ScrollPage.margin + x).rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded()) }
}

final class SideRow: Press {
    let page: PageID
    var chosen = false { didSet { needsDisplay = true; setAccessibilityValue(chosen ? "selected" : "") } }
    init(_ p: PageID) { page = p; super.init(frame: .zero); label = p.title; setAccessibilityRole(.radioButton) }
    required init?(coder: NSCoder) { fatalError() }
    var height: CGFloat { page.resource == nil ? 30 : 47 }
    override var bleed: CGFloat { chosen ? 8 : 0 }
    private func value() -> String {
        let s = Store.shared, h = s.host; if s.ticks == 0 { return "" }
        switch page {
        case .processes: return Fmt.count(h.processes)
        case .cpu: return Fmt.whole(h.cpu)
        case .memory: return h.memory.total > 0 ? Fmt.whole(Float(100 * Double(h.memory.total - h.memory.free - h.memory.cached) / Double(h.memory.total))) : ""
        case .gpu: return h.gpuPresent ? Fmt.whole(h.gpu.utilization) : ""
        case .energy: return h.totalWatts.isFinite && h.totalWatts > 0 ? Fmt.watts(h.totalWatts) : ""
        case .disk: return Fmt.rate(h.diskRead + h.diskWrite)
        case .network: return Fmt.rate(h.netIn + h.netOut)
        case .ports: let n = Set(s.connections.filter { $0.listening }.map { "\($0.lport)/\($0.pid)" }).count; return n > 0 ? Fmt.count(n) : ""
        case .measure: return Meters.shared.running.last.map { $0.waiting ? "waiting" : BillCard.clock($0.bill.seconds) } ?? ""
        case .startup: return Jobs.shared.known ? Fmt.count(Jobs.shared.list.count) : ""
        default: return ""
        }
    }
    override func paint(_ c: CGContext) {
        wipe(c, P.sidebar)
        let r = bounds.insetBy(dx: 10, dy: 1); if chosen { if !Panel.draw(c, .key, r.insetBy(dx: 2, dy: 2.5)) { c.fill(r, radius: 5, P.plate) } } else if hover { c.fill(r, radius: 5, P.lift) }
        let f = Type.text(13, chosen ? .semibold : .medium), y = page.resource == nil ? bounds.midY : 15
        c.text(page.title, f, P.ink, x: 22, y: CGContext.middle(f, y))
        let v = Type.din(14); c.text(value(), v, chosen ? P.ink : P.dim, x: bounds.width - 22, y: CGContext.middle(v, y), .right)
        guard let res = page.resource else { return }
        let s = Store.shared, box = CGRect(x: 22, y: 25, width: bounds.width - 44, height: 16), n = s.time.count, step: CGFloat = 1.5, look = Int(box.width / step) + 2, back = chosen ? P.plate : P.sidebar
        func peak(_ a: (Int) -> Float, _ least: Float) -> Float { var m = least; for i in 0..<min(n, look) { let v = a(i); if v.isFinite { m = max(m, v) } }; return m }
        let get: (Int) -> Float, top: Float
        switch res {
        case .cpu: get = { s.at(.cpu, $0) }; top = 100
        case .memory: let t = Float(max(s.host.memory.total, 1)); get = { (s.at(.wired, $0) + s.at(.app, $0) + s.at(.compressed, $0)) / t }; top = 1
        case .gpu: get = { s.at(.gpu, $0) }; top = 100
        case .energy: get = { s.at(.watts, $0) }; top = peak(get, 15)
        case .disk: get = { s.at(.diskRead, $0) + s.at(.diskWrite, $0) }; top = peak(get, 5e6)
        case .network: get = { s.at(.netIn, $0) + s.at(.netOut, $0) }; top = peak(get, 2e5)
        }
        Plot.strip(c, box, count: n, step: step, top: top, P.hue(res), Wall.ready ? P.hue(res).alpha(P.dark ? 0.28 : 0.22) : back.mixed(P.hue(res), P.dark ? 0.26 : 0.2), rich: Panel.ready, get)
    }
    override func accessibilityLabel() -> String? { page.title + " " + value() }
}

final class Sidebar: Board {
    private(set) var rows = PageID.allCases.map { SideRow($0) }
    let speed = PlateButton("", glyph: "timer", style: .quiet), pause = PlateButton("", glyph: "pause.fill", style: .quiet), find = PlateButton("", glyph: "magnifyingglass", style: .quiet)
    var onPick: ((PageID) -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        for r in rows { r.onPress = { [weak self] in self?.onPick?(r.page) }; addSubview(r) }
        speed.size = 12; pause.size = 12; pause.setAccessibilityLabel("Pause"); find.setAccessibilityLabel("Find anything"); find.toolTip = "Find anything, ⌘K"; add(speed, pause, find); setAccessibilityRole(.radioGroup); setAccessibilityLabel("Pages")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout(); var y: CGFloat = 50
        for r in rows {
            if r.page == .cpu || r.page == .ports { y += 13 }
            r.frame = CGRect(x: 0, y: y, width: bounds.width - 1, height: r.height); y += r.height
        }
        speed.frame = CGRect(x: 12, y: bounds.height - 38, width: min(speed.fitting, bounds.width - 52), height: 26); pause.frame = CGRect(x: bounds.width - 38, y: bounds.height - 38, width: 26, height: 26); find.frame = CGRect(x: bounds.width - 38, y: 13, width: 26, height: 26)
    }
    override func paint(_ c: CGContext) {
        wipe(c, P.sidebar); if !Wall.ready { c.hair(y0: 0, y1: bounds.height, x: bounds.width - 1, P.rule) }
        for r in rows where r.page == .cpu || r.page == .ports { c.hair(x0: 22, x1: bounds.width - 22, y: r.frame.minY - 7, P.rule) }
    }
    override var mouseDownCanMoveWindow: Bool { true }
    func tick() { rows.forEach { $0.needsDisplay = true } }
    func choose(_ p: PageID) { rows.forEach { $0.chosen = $0.page == p } }
}

final class Shell: Board {
    static let sideWidth: CGFloat = 214, topHeight: CGFloat = 54
    let side = Sidebar(), header = HeaderBoard(), holder = Board(), wall = Wall(), behind = Wall()              // the wall, and the inspector's own piece of it
    private(set) var page: PageID = .overview
    private var pages: [PageID: Page] = [:]
    private(set) var current: Page!
    private var tools: [(NSView, CGFloat)] = []
    let inspector: Inspector
    var inspected: Entity? { inspector.entity }
    private var inspectorShown = false

    init() {
        inspector = Inspector(); super.init(frame: .zero)
        inspector.shell = self; header.shell = self
        wall.side = Shell.sideWidth; behind.raised = true; add(wall, holder, header, side, behind, inspector); inspector.isHidden = true; behind.isHidden = true
        side.onPick = { [weak self] in self?.open($0) }
        side.speed.onPress = { [weak self] in self?.speedMenu() }
        side.pause.onPress = { AppControl.shared.togglePause() }; side.find.onPress = { [weak self] in self?.askAnything() }
        syncSpeed(); registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    private func make(_ p: PageID) -> Page {
        switch p {
        case .overview: OverviewPage(self)
        case .processes: ProcessesPage(self)
        case .cpu: CPUPage(self)
        case .memory: MemoryPage(self)
        case .gpu: GPUPage(self)
        case .energy: EnergyPage(self)
        case .disk: DiskPage(self)
        case .network: NetworkPage(self)
        case .ports: PortsPage(self)
        case .history: HistoryPage(self)
        case .startup: StartupPage(self)
        case .measure: MeasurePage(self)
        }
    }
    func open(_ p: PageID) {
        stopAsking(); if current != nil && p == page { return }
        current?.removeFromSuperview(); tools.forEach { $0.0.removeFromSuperview() }
        page = p; let v = pages[p] ?? make(p); pages[p] = v; current = v; holder.addSubview(v); v.frame = holder.bounds
        tools = v.tools; tools.forEach { header.addSubview($0.0) }
        side.choose(p); Settings.page = p.rawValue; v.opened(); v.tick(); layoutHeader(); needsLayout = true; header.needsDisplay = true
        window?.title = "Engine Room: " + p.title; AppControl.shared.retune()
    }
    /// Goes to a page and selects something on it.
    func reveal(_ e: Entity) { inspect(e); }
    func inspect(_ e: Entity?) {
        inspector.show(e); let on = e != nil; if on != inspectorShown { inspectorShown = on; inspector.isHidden = !on; behind.isHidden = !on; needsLayout = true; layoutSubtreeIfNeeded() }
        AppControl.shared.retune()
    }
    // One box to find anything with, over the whole window.
    private(set) var asking: AskBox?
    private weak var before: NSView?                                                         // what the keyboard spoke to until then
    func askAnything(_ text: String = "") {
        if asking != nil { stopAsking(); return }; let was = window?.firstResponder; before = (was as? NSText)?.delegate as? NSView ?? was as? NSView; let a = AskBox(self, text); asking = a; addSubview(a); a.layoutSubtreeIfNeeded(); a.focus(); AppControl.shared.retune(); AppControl.shared.sampler.now()
    }
    func stopAsking() { guard let a = asking else { return }; asking = nil; a.removeFromSuperview(); window?.makeFirstResponder(before?.window == nil ? nil : before); AppControl.shared.retune() }
    /// Everything that has something open in a file, a folder or a disk.
    func whoUses(_ path: String) { open(.processes); processes.scope = .all; processes.look(for: path) }
    // A file dropped anywhere on the window asks the same question.
    private let dropNote = DropNote()
    private func dropped(_ i: NSDraggingInfo) -> URL? { (i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first }
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation {
        guard let u = dropped(i) else { return [] }; dropNote.name = u.lastPathComponent; dropNote.frame = holder.frame; if dropNote.superview == nil { addSubview(dropNote) }; return .generic
    }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { dropNote.superview == nil ? [] : .generic }
    override func draggingExited(_ i: NSDraggingInfo?) { dropNote.removeFromSuperview() }
    override func draggingEnded(_ i: NSDraggingInfo) { dropNote.removeFromSuperview() }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool { dropNote.removeFromSuperview(); guard let u = dropped(i) else { return false }; whoUses(u.path); return true }
    var processes: ProcessesPage { if let p = pages[.processes] as? ProcessesPage { return p }; let p = ProcessesPage(self); pages[.processes] = p; return p }

    override func layout() {
        super.layout()
        let w = Shell.sideWidth, t = Shell.topHeight
        // Tables make room for the inspector; pictures would be squeezed out of shape, so it slides over them.
        let docks = !(current is ScrollPage) || bounds.width > 1620, iw: CGFloat = inspectorShown && docks ? Inspector.width : 0
        wall.frame = bounds; side.frame = CGRect(x: 0, y: 0, width: w, height: bounds.height)
        header.frame = CGRect(x: w, y: 0, width: bounds.width - w - iw, height: t)
        holder.frame = CGRect(x: w, y: t, width: bounds.width - w - iw, height: bounds.height - t); current?.frame = holder.bounds
        inspector.frame = CGRect(x: bounds.width - Inspector.width, y: 0, width: Inspector.width, height: bounds.height); behind.frame = inspector.frame
        asking?.frame = bounds; layoutHeader(); header.needsDisplay = true
    }
    /// Tools take their full width where there is room. Where there is not, the search box shrinks first, then buttons drop their
    /// words, and last the title goes, as the sidebar shows it too.
    private func layoutHeader() {
        let gaps = 10 * CGFloat(max(tools.count - 1, 0)), all = header.bounds.width - ScrollPage.margin * 2, title = Ink.width(page.title, HeaderBoard.face) + 24
        var w = tools.map(\.1); let search = tools.firstIndex { $0.0 is SearchBox }
        func spare(_ t: CGFloat) -> CGFloat { all - t - gaps - w.reduce(0, +) }
        if spare(title) < 0, let i = search { w[i] = max(120, w[i] + spare(title)) }
        if spare(title) < 0 { for (i, t) in tools.enumerated() { if let b = t.0 as? PlateButton, b.glyph != nil { w[i] = PlateButton.bareWidth } } }
        header.showsTitle = spare(title) >= 0; let left = spare(header.showsTitle ? title : 0); if left > 0, let i = search { w[i] = min(tools[i].1, w[i] + left) }
        header.taken = w.reduce(0, +) + gaps; var x = header.bounds.width - ScrollPage.margin
        for (i, t) in tools.enumerated().reversed() { x -= w[i]; t.0.frame = CGRect(x: x, y: 14, width: w[i], height: 28); x -= 10 }
    }
    override var isHolder: Bool { true }
    override var ground: CGColor? { P.ground }
    override func viewWillStartLiveResize() { super.viewWillStartLiveResize(); Slate.hurry = true }
    override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); Slate.hurry = false; redrawTree() }

    func tick() { side.tick(); current?.tick(); (current as? ScrollPage)?.refit(); if inspectorShown { inspector.tick() }; asking?.tick(); header.needsDisplay = true }

    // MARK: Speed

    static let speeds: [(String, Double)] = [("Twice a second", 0.5), ("Every second", 1), ("Every 2 seconds", 2), ("Every 5 seconds", 5)]
    func syncSpeed() {
        side.speed.label = AppControl.shared.paused ? "Paused" : Shell.speeds.first { $0.1 == Settings.interval }?.0 ?? "Every \(Fmt.fix(Settings.interval, 0)) s"
        side.pause.glyph = AppControl.shared.paused ? "play.fill" : "pause.fill"; side.pause.setAccessibilityLabel(AppControl.shared.paused ? "Resume" : "Pause"); side.needsLayout = true
    }
    private func speedMenu() {
        let m = NSMenu(); for (n, v) in Shell.speeds { m.addItem(MenuItem(n, state: Settings.interval == v) { Settings.interval = v }) }
        m.popUp(positioning: nil, at: CGPoint(x: 0, y: -8), in: side.speed)
    }
}

/// What letting go of a file would do.
final class DropNote: Board {
    var name = "" { didSet { needsDisplay = true } }
    override func paint(_ c: CGContext) {
        c.clear(bounds); c.fill(bounds, P.ground.alpha(0.965)); let r = bounds.insetBy(dx: ScrollPage.margin, dy: 14), f = Type.din(25)
        c.saveGState(); c.setStrokeColor(P.brass); c.setLineWidth(2); c.setLineDash(phase: 0, lengths: [9, 6]); c.addPath(CGPath(roundedRect: r, cornerWidth: 8, cornerHeight: 8, transform: nil)); c.strokePath(); c.restoreGState()
        c.text("Who is using \(name)?", f, P.ink, x: bounds.midX, y: bounds.midY, .center, max: r.width - 60, middle: true)
        c.text("Let go to see every program that has it open.", Type.text(13), P.dim, x: bounds.midX, y: bounds.midY + 26, .center)
    }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

/// The strip above a page. Dragging it moves the window.
final class HeaderBoard: Board {
    weak var shell: Shell?
    static var face: Face { Type.din(23) }
    fileprivate var showsTitle = true, taken: CGFloat = 0
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); guard let s = shell, s.current != nil, showsTitle else { return }
        let w = c.text(s.page.title, HeaderBoard.face, P.ink, x: ScrollPage.margin, y: 36), room = bounds.width - ScrollPage.margin * 2 - w - taken - 28
        if room > 60 { c.text(s.current.heading, Type.text(12.5), P.dim, x: ScrollPage.margin + w + 14, y: 36, max: room) }
    }
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseUp(with e: NSEvent) { if e.clickCount == 2 { window?.performZoom(nil) } }
}
