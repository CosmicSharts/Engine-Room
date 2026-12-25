//  SettingsWindow.swift

import AppKit
import ServiceManagement

private final class CheckRow: Press {
    var on: () -> Bool = { false }, note = ""
    override var bleed: CGFloat { 9 }
    convenience init(_ t: String, _ n: String = "", _ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) { self.init(); label = t; note = n; on = get; setAccessibilityRole(.checkBox); onPress = { [weak self] in set(!get()); self?.needsDisplay = true } }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); Panel.tick(c, CGRect(x: 0.5, y: 4.5, width: 15, height: 15), on(), hover: hover)
        c.text(label, Type.text(13), P.ink, x: 26, y: 17); if !note.isEmpty { c.text(note, Type.text(11.5), P.dim, x: 26, y: 34, max: bounds.width - 26) }
    }
    override func accessibilityValue() -> Any? { on() ? 1 : 0 }
}

/// Several short words to tick, three to a line.
private final class PickRow: Board {
    private var words: [String] = [], on: (Int) -> Bool = { _ in false }, press: (Int) -> Void = { _ in }
    private var hover = -1 { didSet { if hover != oldValue { needsDisplay = true } } }
    override var bleed: CGFloat { 9 }
    convenience init(_ w: [String], _ get: @escaping (Int) -> Bool, _ set: @escaping (Int) -> Void) { self.init(); words = w; on = get; press = set; setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Figures in the menu bar"); Settings.changed.append { [weak self] in self?.needsDisplay = true } }
    private func cell(_ i: Int) -> CGRect { CGRect(x: CGFloat(i % 3) * 92, y: CGFloat(i / 3) * 24, width: 88, height: 24) }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground)
        for (i, w) in words.enumerated() {
            let r = cell(i); Panel.tick(c, CGRect(x: r.minX + 0.5, y: r.minY + 4.5, width: 15, height: 15), on(i), hover: hover == i); c.text(w, Type.text(12.5), P.ink, x: r.minX + 22, y: r.minY + 16.5)
        }
    }
    private func at(_ e: NSEvent) -> Int { let p = convert(e.locationInWindow, from: nil); return words.indices.first { cell($0).contains(p) } ?? -1 }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)) }
    override func mouseMoved(with e: NSEvent) { hover = at(e) }
    override func mouseExited(with e: NSEvent) { hover = -1 }
    override func mouseUp(with e: NSEvent) { let i = at(e); if i >= 0 { press(i); needsDisplay = true } }
    override var mouseDownCanMoveWindow: Bool { false }
    override func accessibilityChildren() -> [Any]? {
        words.indices.map { i in let e = Tick(); e.setAccessibilityParent(self); e.setAccessibilityRole(.checkBox); e.setAccessibilityLabel(words[i]); e.setAccessibilityValue(on(i) ? 1 : 0); e.setAccessibilityFrameInParentSpace(cell(i)); e.act = { [weak self] in self?.press(i) }; return e }
    }
    private final class Tick: NSAccessibilityElement { var act: () -> Void = {}; override func accessibilityPerformPress() -> Bool { act(); return true } }
}

final class SettingsWindow {
    private var window: NSWindow?
    final class Form: Board {
        fileprivate var parts: [(NSView, CGFloat, CGFloat)] = []                 // view, x, height
        override var isHolder: Bool { true }
        private let wall = Wall()
        override init(frame: NSRect) { super.init(frame: frame); addSubview(wall) }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout(); wall.frame = bounds; var y: CGFloat = 40; for (i, (v, x, h)) in parts.enumerated() { if i > 0, v is SectionHead { y += Form.air }; v.frame = CGRect(x: x, y: y, width: bounds.width - x - 30, height: h); y += h + 6 }
        }
        private static let air: CGFloat = 16                                      // above every heading but the first
        var height: CGFloat { parts.reduce(40) { $0 + $1.2 + 6 + ($1.0 is SectionHead ? Form.air : 0) } - Form.air + 18 }
        func head(_ t: String) { let s = SectionHead(t); parts.append((s, 30, Head.height + 2)); addSubview(s) }
        fileprivate func check(_ t: String, note n: String = "", _ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) { let r = CheckRow(t, n, get, set); parts.append((r, 30, n.isEmpty ? 24 : 40)); addSubview(r) }
        func choice(_ t: String, _ options: [String], _ at: Int, _ set: @escaping (Int) -> Void) { let r = ChoiceRow(t, Tabs(options, selected: at, set)); parts.append((r, 30, 30)); addSubview(r) }
    }
    final class ChoiceRow: Board {
        private var tabs: Tabs!, title = ""
        convenience init(_ t: String, _ b: Tabs) { self.init(); title = t; tabs = b; addSubview(b) }
        override func layout() { super.layout(); tabs.frame = CGRect(x: 170, y: 0, width: bounds.width - 170, height: 28) }
        override func paint(_ c: CGContext) { wipe(c, P.ground); let f = Type.text(13); c.text(title, f, P.ink, x: 0, y: CGContext.middle(f, 14)) }
    }
    func form() -> Form {
        let f = Form(); f.head("Reading the Mac")
        let speeds = [0.5, 1.0, 2.0, 5.0], back = [2.0, 5.0, 15.0]
        f.choice("While you look", ["½ s", "1 s", "2 s", "5 s"], speeds.firstIndex(of: Settings.interval) ?? 1) { Settings.interval = speeds[$0] }; f.choice("In the background", ["2 s", "5 s", "15 s"], back.firstIndex(of: Settings.background) ?? 1) { Settings.background = back[$0] }
        f.choice("Processor use", ["100% is one core", "100% is the whole Mac"], Settings.wholeMac ? 1 : 0) { Settings.wholeMac = $0 == 1 }
        f.head("Appearance"); f.choice("Colours", ["Follow macOS", "Light", "Dark"], Settings.appearance) { Settings.appearance = $0 }; f.choice("Menu bar", ["Off", "Dial", "Dial and figures"], Settings.menuBar) { Settings.menuBar = $0 }
        let picks = PickRow(Figure.allCases.map(\.title), { Settings.menuBar == 2 && Settings.menuFigures.contains(Figure.allCases[$0]) }) { i in
            let f = Figure.allCases[i]; var l = Settings.menuBar == 2 ? Settings.menuFigures : []; if let k = l.firstIndex(of: f) { l.remove(at: k) } else { l.append(f) }; if l.isEmpty { Settings.menuBar = 1 } else { Settings.menuFigures = l; if Settings.menuBar != 2 { Settings.menuBar = 2 } }
        }
        f.parts.append((picks, 209, 50)); f.addSubview(picks)
        f.check("Move the dial on the Dock icon", { Settings.dockDial }) { Settings.dockDial = $0 }
        f.check("Keep a small dial on top of other windows", { Settings.companion }) { Settings.companion = $0 }
        f.head("Running"); f.check("Keep running when the window is closed", note: "Needs the menu bar dial, so there is a way back.", { Settings.keepRunning }) { Settings.keepRunning = $0 }
        if Bundle.main.bundleIdentifier != nil { f.check("Open at login", note: Login.away ? "It is on a shared disk, which may not be there yet when you log in." : "", { Login.on }) { Login.set($0) } }
        f.check("Keep a history", note: "One line a minute, on this Mac only. A month takes about 15 MB.", { Settings.history }) { Settings.history = $0 }
        f.head("Tell me when"); func alert(_ t: String, _ g: @escaping () -> Bool, _ s: @escaping (Bool) -> Void) { f.check(t, g) { s($0); if $0 { Alerts.shared.allow() } } }
        alert("memory runs out", { Settings.alertMemory }) { Settings.alertMemory = $0 }; alert("an app stops responding", { Settings.alertSilent }) { Settings.alertSilent = $0 }; alert("an app has been busy for ten minutes", { Settings.alertCPU }) { Settings.alertCPU = $0 }; alert("heat slows the Mac down", { Settings.alertHeat }) { Settings.alertHeat = $0 }; alert("the startup disk is nearly full", { Settings.alertDisk }) { Settings.alertDisk = $0 }
        return f
    }
    func show() {
        if window == nil {
            let f = form(), w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: f.height), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false); w.title = "Settings"; w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false; w.contentView = f; w.center(); window = w
        }
        window?.backgroundColor = P.ground.ns; window?.makeKeyAndOrderFront(nil); NSApp.activate()
    }
    func restyle() { window?.backgroundColor = P.ground.ns; window?.contentView?.restyleTree() }
}

/// Opening at login, which macOS looks after.
enum Login {
    static var on: Bool { SMAppService.mainApp.status == .enabled }
    static var away: Bool { Bundle.main.bundlePath.hasPrefix("/Volumes/") }
    static func set(_ want: Bool) {
        var problem: Error?; do { if want { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { problem = error }
        if want, SMAppService.mainApp.status == .requiresApproval { Say.sheet("macOS asks you to allow this", "Switch Engine Room on under Login Items in System Settings.", "Open System Settings") { SMAppService.openSystemSettingsLoginItems() } }
        else if on != want, let e = problem { Say.sheet(want ? "Engine Room cannot open at login" : "Engine Room still opens at login", e.localizedDescription) }
    }
}
