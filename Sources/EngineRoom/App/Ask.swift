//  Ask.swift
//  One box for everything. A few letters find a page, an app, a process or a port; a word such as "quit" or "pause" beside the
//  name says what should be done to it; a path asks who is using it.

import AppKit

enum Finds {
    struct Hit {
        enum Mark { case entity(Entity), glyph(String), picture(String, String) }
        let id: String, mark: Mark, title: String, note: String
        var fit: Float
        var value: () -> String = { "" }, acts = false
        let run: (Shell) -> Void
    }

    // MARK: How well something fits

    static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    /// A name taken apart once and remembered, as every letter typed goes through all of them.
    private final class Name { let plain: String, words: [Substring], first: String; init(_ s: String) { plain = Finds.plain(s); words = plain.split { !$0.isLetter && !$0.isNumber }; first = String(words.compactMap(\.first)) } }
    private static var names: [String: Name] = [:]
    private static func name(_ s: String) -> Name { if let n = names[s] { return n }; if names.count > 6000 { names = [:] }; let n = Name(s); names[s] = n; return n }
    /// 1 for the very name, then its start, one of its words, the start of a word, the first letters of its words, and somewhere inside. Nil: not at all.
    static func fit(_ typed: String, _ s: String) -> Float? {
        if typed.isEmpty { return 0 }; let n = name(s); if n.plain == typed { return 1 }; if n.plain.hasPrefix(typed) { return 0.9 }
        if n.words.contains(where: { $0 == typed }) { return 0.88 }; if n.words.contains(where: { $0.hasPrefix(typed) }) { return 0.75 }
        if typed.count > 1 { if n.first.hasPrefix(typed) { return 0.6 }; if n.plain.contains(typed) { return 0.5 } }
        return nil
    }
    /// Each word typed has to fit the name, or for a little less something else it goes by. Where that was chosen by hand (`sure`), a whole word is as good as the name.
    static func fit(_ typed: [String], _ s: String, _ also: String = "", sure: Bool = false) -> Float? {
        if typed.isEmpty { return 0 }; if typed.count > 1, let f = fit(typed.joined(separator: " "), s) { return f }; var sum: Float = 0
        for t in typed {
            let other = sure && name(also).words.contains { $0 == t } ? 0.95 : fit(t, also).map { $0 * 0.8 }
            guard let f = [fit(t, s), other].compactMap({ $0 }).max() else { return nil }; sum += f
        }
        return sum / Float(typed.count)
    }

    // MARK: What there is

    static let pages: [(page: PageID, also: String, glyph: String)] = [(.overview, "home dial plant start", "gauge.with.needle"), (.processes, "apps programs tasks list table", "list.bullet"), (.cpu, "processor cores load", "cpu"), (.memory, "ram swap pressure", "memorychip"),
        (.gpu, "graphics", "cube.transparent"), (.energy, "power battery watts heat temperature hot fans", "bolt"), (.disk, "storage ssd drive reads writes", "internaldrive"), (.network, "internet connections wifi ethernet traffic download upload", "network"), (.ports, "listening servers localhost", "door.left.hand.open"), (.history, "log past crashes crashed yesterday week", "clock.arrow.circlepath"), (.startup, "login items launch agents daemons autostart boot background jobs schedule timetable cron launchd", "alarm"), (.measure, "cost costs meter stopwatch compare runs render benchmark energy", "stopwatch")]

    private static func about(_ e: Entity) -> String {
        if let p = e as? Proc { let g = p.group.map { $0.name == p.name ? "" : " in \($0.name)" } ?? ""; return "process \(p.pid)\(g)" }
        if let g = e as? AppGroup, g.procs.count > 1 { return Fmt.plural(g.procs.count, "process", "processes") }; return e.detail
    }
    private static func figures(_ e: Entity) -> String { "\(Entity.format(.cpu, e.steady.cpu))   \(Fmt.memory(e.memory))" }
    /// The apps and processes a few words stand for, best first. Of many processes with one name in one app the busiest speaks for all.
    static func things(_ typed: [String], _ most: Int) -> [(e: Entity, fit: Float)] {
        let s = Store.shared; if typed.isEmpty { return s.top(.cpu, most).map { ($0, 0.5) } }
        func weight(_ e: Entity) -> Float { min(0.08, 0.025 * log10(1 + max(0, e.steady.cpu)) + 0.015 * log10(1 + Float(e.memory) / 1e8)) }
        var out: [(e: Entity, fit: Float)] = s.groups.compactMap { g in fit(typed, g.name, g.detail).map { (g, $0 + weight(g) + (g.lead?.who.kind == .app ? 0.06 : 0.02)) } }, best: [String: (e: Entity, fit: Float)] = [:]
        for p in s.list where p.alive && p.group?.name != p.name { if let f = fit(typed, p.name) { let k = "\(p.name)\u{0}\(p.group?.id ?? 0)", v = f * 0.85 + weight(p); if v > best[k]?.fit ?? 0 { best[k] = (p, v) } } }
        out += best.values; return Array(out.sorted { $0.fit != $1.fit ? $0.fit > $1.fit : $0.e.id < $1.e.id }.prefix(most))
    }
    private static func hit(_ e: Entity, _ f: Float, note: String? = nil, value: (() -> String)? = nil) -> Hit { Hit(id: "e\(e.id)", mark: .entity(e), title: e.name, note: note ?? about(e), fit: f, value: value ?? { figures(e) }) { $0.inspect(e) } }

    /// A number means whatever listens on that port, or the process with that ID.
    private static func numbered(_ d: String) -> [(e: Entity, fit: Float, why: String)] {
        let s = Store.shared; var seen = Set<Int32>(), l: [(e: Entity, fit: Float, why: String)] = []
        for c in s.connections where c.listening && String(c.lport) == d { if let p = s.procs[c.pid], seen.insert(c.pid).inserted { l.append((p, 0.99, "on port \(d)")) } }
        if let n = Int32(d), let p = s.procs[n], !seen.contains(n) { l.append((p, 0.97, about(p))) }; return l
    }

    // MARK: What can be done

    enum Verb: CaseIterable {
        case quit, pause, resume, slow, awake, tell, quiet, measure, finder, sample, front
        var words: [String] {
            switch self {
            case .quit: ["quit", "kill", "stop", "end", "close"]
            case .pause: ["pause", "freeze", "suspend"]
            case .resume: ["resume", "continue", "unpause"]
            case .slow: ["slow", "background", "throttle"]
            case .awake: ["awake", "caffeinate"]
            case .tell: ["tell", "notify", "watch"]
            case .quiet: ["quiet"]
            case .measure: ["measure", "cost", "clock", "benchmark"]
            case .finder: ["reveal", "finder"]
            case .sample: ["sample"]
            case .front: ["front", "switch", "bring"]
            }
        }
        /// Three letters are enough to be understood.
        static func of(_ w: String) -> Verb? { w.count < 3 ? nil : allCases.first { $0.words.contains(w) } ?? allCases.first { $0.words.contains { $0.hasPrefix(w) } } }
        func hit(_ e: Entity, _ f: Float, _ why: String? = nil) -> Hit? {
            let mine = Act.procs([e]).contains { $0.isMine && $0.pid > 1 }, lead = e as? Proc ?? (e as? AppGroup)?.lead, l = Lookout.shared
            func make(_ t: String, _ g: String, _ run: @escaping (Shell) -> Void) -> Hit { Hit(id: "\(self) \(e.id)", mark: .entity(e), title: t, note: why ?? Finds.about(e), fit: f, value: { Finds.figures(e) }, acts: true, run: run) }
            switch self {
            case .quit: return Act.canQuit(e) ? make("Quit \(e.name)…", "xmark") { Act.quit([e], from: $0.window) } : nil
            case .pause: return mine && !Act.isPaused(e) ? make("Pause \(e.name)", "pause") { _ in Act.pause([e], true) } : nil
            case .resume: return mine && Act.isPaused(e) ? make("Resume \(e.name)", "play") { _ in Act.pause([e], false) } : nil
            case .slow: let on = Act.isSlowed(e); return mine ? make(on ? "Let \(e.name) Back on the Fast Cores" : "Keep \(e.name) Off the Fast Cores", "tortoise") { _ in Act.slow([e], !on) } : nil
            case .awake: return make(l.isWatching(e, .awake) ? "Let the Mac Sleep Again" : "Keep the Mac Awake Until \(e.name) Ends", "cup") { _ in l.watch(e, .awake) }
            case .tell: return make(l.isWatching(e, .ends) ? "Say Nothing When \(e.name) Ends" : "Tell Me When \(e.name) Ends", "bell") { _ in l.watch(e, .ends) }
            case .quiet: return make(l.isWatching(e, .quiet) ? "Say Nothing When \(e.name) Goes Quiet" : "Tell Me When \(e.name) Goes Quiet", "bell") { _ in l.watch(e, .quiet) }
            case .measure: return make(Meters.shared.of(e) != nil ? "Stop Measuring \(e.name)" : "Measure What \(e.name) Uses", "stopwatch") { w in let on = Meters.shared.of(e) != nil; Meters.shared.toggle(e); if !on { w.open(.measure) } }
            case .finder: return lead?.who.path.isEmpty ?? true ? nil : make("Show \(e.name) in the Finder", "folder") { _ in Act.reveal(e) }
            case .sample: return lead.flatMap { p in p.isMine ? make("Sample \(p.name) for Two Seconds", "waveform") { _ in Act.sample(p) } : nil }
            case .front: return lead.flatMap { NSRunningApplication(processIdentifier: $0.pid) }.map { a in make("Bring \(e.name) to the Front", "macwindow") { _ in a.activate() } }
            }
        }
    }
    private struct Command { let title: String, also: String, glyph: String, key: String; let run: (Shell) -> Void }
    private static func commands() -> [Command] {
        let d = NSApp?.delegate as? AppDelegate, held = AppControl.shared.paused, dial = Settings.companion, names = Hosts.shared.on
        var l = [Command(title: "Who Is Using a File or Folder…", also: "open files disk eject busy lsof", glyph: "doc.text.magnifyingglass", key: "⌘O") { _ in d?.askForFile() },
                 Command(title: "Copy a Report", also: "clipboard summary support", glyph: "doc.on.clipboard", key: "⇧⌘C") { _ in Act.copy(Report.text()) },
                 Command(title: "Export Process List…", also: "save csv file", glyph: "square.and.arrow.up", key: "⌘E") { Report.export($0.window) },
                 Command(title: Meters.shared.of(nil) != nil ? "Stop Measuring the Whole Mac" : "Measure the Whole Mac", also: "cost meter stopwatch energy benchmark everything", glyph: "stopwatch", key: "") { w in let on = Meters.shared.of(nil) != nil; Meters.shared.toggle(nil); if !on { w.open(.measure) } },
                 Command(title: "Settings…", also: "preferences options alerts menu bar login speed", glyph: "gearshape", key: "⌘,") { _ in d?.settings.show() },
                 Command(title: held ? "Resume Updates" : "Pause Updates", also: "hold freeze continue", glyph: held ? "play" : "pause", key: "⌘P") { _ in AppControl.shared.togglePause() },
                 Command(title: dial ? "Put the Small Dial Away" : "Keep a Small Dial in Sight", also: "companion floating on top", glyph: "gauge.with.needle", key: "⌥⌘D") { _ in Settings.companion.toggle() },
                 Command(title: names ? "Show Addresses, Not Names" : "Look Up the Names of Computers", also: "dns hosts", glyph: "network", key: "") { Hosts.shared.on.toggle(); $0.redrawTree(); $0.tick() }]
        for (i, t, a, g) in [(1, "Day Look", "light mode appearance theme colours bright white", "sun.max"), (2, "Night Look", "dark mode appearance theme colours black", "moon"), (0, "Look Like macOS", "automatic appearance theme colours system", "circle.lefthalf.filled")] where Settings.appearance != i { l.append(Command(title: t, also: a, glyph: g, key: "") { _ in Settings.appearance = i }) }
        return l
    }
    private static func hit(_ c: Command, _ f: Float) -> Hit { Hit(id: "c\(c.title)", mark: .glyph(c.glyph), title: c.title, note: "", fit: f, value: { c.key }, acts: true, run: c.run) }

    // MARK: Asking

    /// Words that carry no meaning here, so that "tell me when the build ends" is understood.
    private static let small: Set<String> = ["open", "go", "to", "the", "show", "find", "inspect", "me", "when", "until", "ends", "ended", "goes", "in", "is", "a", "keep", "off", "mac", "fast", "cores"]
    static func hits(_ typed: String, most: Int = 8) -> [Hit] {
        let s = Store.shared, line = typed.trimmingCharacters(in: .whitespaces)
        if line.isEmpty {
            var l: [Hit] = []; let why: [(Resource, String, Float)] = [(.cpu, "busiest on the processor", 1), (.memory, "holds the most memory", 1e6), (.gpu, "busiest on the graphics", 3), (.disk, "busiest on the disk", 1e6), (.network, "moves the most data", 1e5)]
            for (r, n, least) in why { if l.count < 4, let e = s.top(r, 1).first, e.value(r) >= least, !l.contains(where: { $0.id == "e\(e.id)" }) { l.append(hit(e, 1, note: n) { Entity.format(r, e.value(r)) }) } }
            return l + commands().prefix(max(0, most - l.count)).map { hit($0, 0) }
        }
        if line.hasPrefix("/") || line.hasPrefix("~") {
            let p = (line as NSString).expandingTildeInPath; var there = p; while there.count > 1 && !FileManager.default.fileExists(atPath: there) { there = (there as NSString).deletingLastPathComponent }
            let known = there == p; return [Hit(id: "path", mark: .glyph("doc.text.magnifyingglass"), title: known ? "Who Is Using \((p as NSString).lastPathComponent)" : "Nothing is there yet", note: known ? "" : "as far as \((there as NSString).abbreviatingWithTildeInPath)", fit: 1) { if known { $0.whoUses(p) } }]
        }
        let all = plain(line).split(separator: " ").map(String.init), words = all.contains { !small.contains($0) } ? all.filter { !small.contains($0) } : all; var out: [Hit] = []
        // Numbers are ports and process IDs
        if all.count == 1, case let d = line.hasPrefix(":") ? String(line.dropFirst()) : line, !d.isEmpty, d.allSatisfy(\.isNumber) {
            var seen = Set<String>()
            for c in s.connections.sorted(by: { $0.lport < $1.lport }) where c.listening && String(c.lport).hasPrefix(d) && seen.count < 6 && seen.insert("\(c.lport) \(c.pid)").inserted {
                let e: Entity? = s.procs[c.pid]; out.append(Hit(id: "p\(c.lport) \(c.pid)", mark: e.map { .entity($0) } ?? .glyph("door.left.hand.open"), title: "Port \(c.lport)", note: e?.name ?? c.process, fit: String(c.lport) == d ? 0.99 : 0.7, value: { e.map(figures) ?? "" }) { w in if let e { w.inspect(e) } else { w.open(.ports) } })
            }
            if !line.hasPrefix(":"), let n = Int32(d), let p = s.procs[n] { out.append(hit(p, 0.98)) }
        }
        for p in pages { if let f = fit(words, p.page.title, p.also, sure: true) { out.append(Hit(id: "page \(p.page)", mark: .glyph(p.glyph), title: p.page.title, note: "page", fit: f + 0.05, value: { p.page.key.isEmpty ? "" : "⌘" + p.page.key }) { $0.open(p.page) }) } }
        for c in commands() { if let f = fit(words, c.title, c.also, sure: true) { out.append(hit(c, f * 0.97)) } }
        for j in Jobs.shared.list where j.home != .login { if let f = fit(words, j.name, j.detail + " " + j.label) { out.append(Hit(id: "j\(j.id)", mark: .picture(j.bundle, j.glyph), title: j.name, note: "job, " + j.starts.prefix(1).lowercased() + j.starts.dropFirst(), fit: f * 0.88, value: { j.state }) { $0.open(.startup); ($0.current as? StartupPage)?.choose(j.id) }) } }
        out += things(words, most).map { hit($0.e, $0.fit) }
        // Something to do, before or after the name
        for (w, rest) in [(words.first, Array(words.dropFirst())), (words.count > 1 ? words.last : nil, Array(words.dropLast())), (all.contains("cores") ? "slow" : nil, words)] {
            guard let w, let v = Verb.of(w) else { continue }; let whole = v.words.contains(w)
            if rest.count == 1, rest[0].allSatisfy(\.isNumber) { out += numbered(rest[0]).compactMap { v.hit($0.e, $0.fit + 0.04, $0.why) } }
            out += things(rest, most * 2).compactMap { v.hit($0.e, rest.isEmpty ? (whole ? 0.8 : 0.55) : $0.fit + 0.04) }
        }
        var seen = Set<String>(); return Array(out.enumerated().sorted { $0.1.fit != $1.1.fit ? $0.1.fit > $1.1.fit : $0.0 < $1.0 }.map(\.1).filter { seen.insert($0.id).inserted }.prefix(most))
    }
}

/// The card that comes down over the window while something is being asked.
final class AskBox: Board, NSTextFieldDelegate {
    private unowned let shell: Shell
    private let card = Card()
    override var isHolder: Bool { true }
    override var ground: CGColor? { .hex(0x000000, P.dark ? 0.46 : 0.20) }
    init(_ s: Shell, _ text: String) {
        shell = s; super.init(frame: s.bounds); addSubview(card); card.field.delegate = self; card.field.stringValue = text; card.onRun = { [weak self] in self?.run() }
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Find anything"); Jobs.shared.refresh(); ask()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); let w = min(640, bounds.width - 80); card.frame = CGRect(x: ((bounds.width - w) / 2).rounded(), y: clamp((bounds.height * 0.15).rounded(), 40, 150), width: w, height: card.height) }
    func focus() { window?.makeFirstResponder(card.field); card.field.currentEditor()?.selectAll(nil) }
    /// Ports are only known once somebody asks for them, so a number is looked up again when they are.
    func tick() { if card.field.stringValue.contains(where: \.isNumber) && !card.moved { let n = Store.shared.connections.count; if n != known { known = n; ask() } }; card.needsDisplay = true }
    private var known = 0
    private func ask() { card.hits = Finds.hits(card.field.stringValue); card.at = 0; card.moved = false; needsLayout = true }
    private func run() { guard card.hits.indices.contains(card.at) else { NSSound.beep(); return }; let h = card.hits[card.at], s = shell; s.stopAsking(); h.run(s) }
    func controlTextDidChange(_ n: Notification) { ask() }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): card.step(1)
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)): card.step(-1)
        case #selector(NSResponder.insertNewline(_:)): run()
        case #selector(NSResponder.cancelOperation(_:)): shell.stopAsking()
        default: return false
        }
        return true
    }
    override func mouseDown(with e: NSEvent) { if !card.frame.contains(convert(e.locationInWindow, from: nil)) { shell.stopAsking() } }
    override var mouseDownCanMoveWindow: Bool { false }
    override func restyle() { card.restyle() }

    private final class Card: Board {
        let field = NSTextField()
        var hits: [Finds.Hit] = [] { didSet { needsDisplay = true } }
        var at = 0 { didSet { if at != oldValue { needsDisplay = true } } }
        var moved = false
        var onRun: (() -> Void)?
        private static let top: CGFloat = 64, row: CGFloat = 38, foot: CGFloat = 34
        var height: CGFloat { Card.top + CGFloat(max(hits.count, 1)) * Card.row + Card.foot }
        override var bleed: CGFloat { 64 }
        init() {
            super.init(frame: .zero); field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none; field.font = .systemFont(ofSize: 17); field.cell?.isScrollable = true; field.cell?.usesSingleLineMode = true; field.setAccessibilityLabel("Find anything"); addSubview(field); restyle()
        }
        required init?(coder: NSCoder) { fatalError() }
        override func restyle() { field.textColor = P.ink.ns; field.placeholderAttributedString = NSAttributedString(string: "Find anything, or say what to do", attributes: [.foregroundColor: P.faint.ns, .font: NSFont.systemFont(ofSize: 17)]) }
        override func layout() { super.layout(); field.frame = CGRect(x: 48, y: 21, width: bounds.width - 70, height: 23) }
        func step(_ d: Int) { if hits.isEmpty { return }; moved = true; at = (at + d + hits.count) % hits.count }
        private func rect(_ i: Int) -> CGRect { CGRect(x: 12, y: Card.top + CGFloat(i) * Card.row, width: bounds.width - 24, height: Card.row) }
        override func paint(_ c: CGContext) {
            let k = abs(c.ctm.a)                                                             // shadows are measured in the picture's own pixels
            for (x, y, blur, dark) in [(12, 22, 54, P.dark ? 0.8 : 0.42), (3, 6, 14, P.dark ? 0.5 : 0.2)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                c.saveGState(); c.setShadow(offset: CGSize(width: x * k, height: -y * k), blur: blur * k, color: CGColor(gray: 0, alpha: dark)); c.fill(bounds.insetBy(dx: 1, dy: 1), radius: 5, P.plate); c.restoreGState()
            }
            if !Panel.draw(c, .key, bounds) { c.stroke(bounds.insetBy(dx: 0.5, dy: 0.5), radius: 5, P.rule) }
            let slot = CGRect(x: 14, y: 14, width: bounds.width - 28, height: 37); if !Panel.draw(c, .slot, slot) { c.fill(slot, radius: 4, P.ground); c.stroke(slot.insetBy(dx: 0.5, dy: 0.5), radius: 4, P.rule) }
            Glyph.draw(c, "magnifyingglass", center: CGPoint(x: 32, y: slot.midY), size: 14, P.dim, .medium)
            if hits.isEmpty { c.text("Nothing goes by that name.", Type.text(13), P.dim, x: bounds.midX, y: CGContext.middle(Type.text(13), Card.top + Card.row / 2), .center) }
            for (i, h) in hits.enumerated() {
                let r = rect(i), on = i == at, ink = on ? P.selectionInk : P.ink, dim = on ? P.selectionDim : P.dim, f = Type.text(13.5, .medium), y = CGContext.middle(f, r.midY), box = CGRect(x: r.minX + 10, y: r.midY - 10, width: 20, height: 20)
                if on { let q = CGRect(x: r.minX, y: r.minY + 1, width: r.width, height: r.height - 3); if !Panel.tile(c, q, P.selection) { c.fill(q, radius: 4, P.selection) } }
                switch h.mark { case .entity(let e): c.icon(e, in: box, ink: dim); case .glyph(let g): Glyph.draw(c, g, center: CGPoint(x: box.midX, y: box.midY), size: 14, dim, .regular); case .picture(let b, let g): c.icon(bundle: b, glyph: g, in: box, ink: dim) }
                let v = h.value(), vw = v.isEmpty ? 0 : c.text(v, Type.digits(12), dim, x: r.maxX - 12, y: y, .right) + 16, room = r.width - 54 - vw, w = c.text(h.title, f, ink, x: r.minX + 42, y: y, max: room)
                if !h.note.isEmpty, room - w > 40 { c.text(h.note, Type.text(12), dim, x: r.minX + 52 + w, y: y, max: room - w - 14) }
            }
            let f = Type.text(11), y = bounds.height - 13; c.text(field.stringValue.isEmpty ? "Try a name, a port such as 3000, a path such as ~/Movies, or quit, pause, awake and a name." : "Return \(hits.indices.contains(at) && hits[at].acts ? "does" : "opens") it, the arrows choose, Escape closes.", f, P.faint, x: 24, y: y, max: bounds.width - 48)
        }
        // The pointer chooses too
        override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self)) }
        private func row(_ e: NSEvent) -> Int? { let p = convert(e.locationInWindow, from: nil); return hits.indices.first { rect($0).contains(p) } }
        override func mouseMoved(with e: NSEvent) { if let i = row(e) { at = i; moved = true } }
        override func mouseDown(with e: NSEvent) { if let i = row(e) { at = i } }
        override func mouseUp(with e: NSEvent) { if row(e) == at { onRun?() } }
        override var mouseDownCanMoveWindow: Bool { false }
        private final class Line: NSAccessibilityElement { var act: () -> Void = {}; override func accessibilityPerformPress() -> Bool { act(); return true } }
        override func accessibilityChildren() -> [Any]? {
            [field] + hits.indices.map { i in let e = Line(); e.setAccessibilityParent(self); e.setAccessibilityRole(.button); e.setAccessibilityLabel([hits[i].title, hits[i].note, hits[i].value()].filter { !$0.isEmpty }.joined(separator: ", ")); e.setAccessibilitySelected(i == at); e.setAccessibilityFrameInParentSpace(rect(i)); e.act = { [weak self] in self?.at = i; self?.onRun?() }; return e }
        }
    }
}
