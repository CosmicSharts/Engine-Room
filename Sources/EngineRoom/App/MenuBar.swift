//  MenuBar.swift
//  The small dial in the menu bar, the panel under it, the live Dock icon and the alerts.

import AppKit
import UserNotifications

/// What can stand beside the dial in the menu bar.
enum Figure: Int, CaseIterable {
    case cpu, gpu, memory, heat, power, network
    var title: String { ["CPU", "GPU", "Memory", "Heat", "Power", "Network"][rawValue] }
    var label: String { ["CPU", "GPU", "MEM", "HEAT", "POWER", ""][rawValue] }
    /// The widest it gets, so that nothing in the menu bar shifts as figures change.
    var widest: String { ["100%", "100%", "100%", "100°", "100 W", "↓ 000 MB/s"][rawValue] }
    func text(_ h: HostSample) -> String {
        switch self {
        case .cpu: Fmt.whole(h.cpu)
        case .gpu: h.gpuPresent ? Fmt.whole(h.gpu.utilization) : "–"
        case .memory: h.memory.total > 0 ? Fmt.whole(Float(100 * Double(h.memory.total - h.memory.free - h.memory.cached) / Double(h.memory.total))) : "–"
        case .heat: h.heat.cpu.isFinite ? Fmt.fix(Double(h.heat.cpu), 0) + "°" : "–"
        case .power: h.totalWatts.isFinite ? Fmt.fix(Double(h.totalWatts), 0) + " W" : h.cpuWatts >= 0 ? Fmt.fix(Double(h.cpuWatts + max(h.gpuWatts, 0)), 0) + " W" : "–"
        case .network: "↓ \(Fmt.rate(h.netIn))\n↑ \(Fmt.rate(h.netOut))"
        }
    }
    /// The dial and the chosen figures in one picture, which macOS colours to suit the menu bar.
    static func strip(_ list: [Figure], _ h: HostSample, load: Float) -> NSImage {
        let small = Type.text(7.5, .semibold), big = Type.digits(11.5, .medium), twin = Type.digits(9, .medium), gap: CGFloat = 8, high: CGFloat = 22, dial = Telegraph.small(18, load: load)
        let wide = list.map { f in ceil(max(Ink.width(f.label, small), Ink.width(f.widest, f == .network ? twin : big))) }, W = 18 + wide.reduce(0) { $0 + $1 + gap }
        let i = NSImage(size: NSSize(width: W, height: high), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            dial.draw(in: NSRect(x: 0, y: 2, width: 18, height: 18), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil); c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            var x: CGFloat = 18; let ink = CGColor(gray: 0, alpha: 1), soft = CGColor(gray: 0, alpha: 0.72)
            for (f, w) in zip(list, wide) {
                x += gap; let t = f.text(h).split(separator: "\n").map(String.init)
                if t.count == 2 { c.text(t[0], twin, ink, x: x + w, y: 9.5, .right); c.text(t[1], twin, ink, x: x + w, y: 19.5, .right) }
                else { c.text(f.label, small, soft, x: x + w, y: 8, .right); c.text(t.first ?? "", big, ink, x: x + w, y: 19, .right) }
                x += w
            }
            return true
        }
        i.isTemplate = true; return i
    }
}

final class MenuBar: NSObject, NSPopoverDelegate {
    private unowned let app: AppDelegate
    private var item: NSStatusItem?, popover: NSPopover?, glance: Glance?, shownAngle: CGFloat = -999, shownText = ""
    init(_ a: AppDelegate) { app = a; super.init(); sync() }
    func sync() {
        if Settings.menuBar == 0 { if let i = item { NSStatusBar.system.removeStatusItem(i); item = nil }; return }
        if item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); i.autosaveName = "dial"; item = i
            i.button?.target = self; i.button?.action = #selector(press); i.button?.sendAction(on: [.leftMouseUp, .rightMouseUp]); i.button?.imagePosition = .imageOnly
        }
        shownAngle = -999; tick()
    }
    func tick() {
        guard let b = item?.button else { return }; let h = Store.shared.host, load = max(h.cpu, h.gpuPresent ? h.gpu.utilization : 0), a = Telegraph.angle(load), list = Settings.menuBar == 2 ? Settings.menuFigures : [], t = list.map { $0.text(h) }.joined(separator: "|")
        if abs(a - shownAngle) > 5 || t != shownText {
            shownAngle = a; shownText = t; b.image = list.isEmpty ? Telegraph.small(18, load: load) : Figure.strip(list, h, load: load)
            b.setAccessibilityLabel("Engine Room, \(Telegraph.orders[Telegraph.order(load)])" + list.map { ", \($0.title) \($0.text(h).replacingOccurrences(of: "\n", with: ", "))" }.joined())
        }
        if popover?.isShown == true { glance?.needsDisplay = true }
    }
    func redraw() { glance?.needsDisplay = true }
    func restyle() { glance?.superview?.restyleTree() }
    @objc private func press() {
        if NSApp.currentEvent?.type == .rightMouseUp { let m = NSMenu(); m.addItem(MenuItem("Open Engine Room") { [weak self] in self?.app.showWindow() }); m.addItem(MenuItem("Settings…") { [weak self] in self?.app.settings.show() }); let k = MenuItem("Keep a Small Dial in Sight") { Settings.companion.toggle() }; k.state = Settings.companion ? .on : .off; m.addItem(k); m.addItem(.separator()); m.addItem(MenuItem("Quit Engine Room") { NSApp.terminate(nil) })
            item?.menu = m; item?.button?.performClick(nil); item?.menu = nil; return }
        if let p = popover, p.isShown { p.performClose(nil); return }
        let g = glance ?? Glance(); glance = g; g.onOpen = { [weak self] p in self?.popover?.performClose(nil); self?.app.showWindow(); self?.app.shell.open(p) }
        g.onPick = { [weak self] e in self?.popover?.performClose(nil); self?.app.showWindow(); self?.app.shell.inspect(e) }
        let c = NSViewController(); g.frame.size = Glance.size; c.view = OnWall(g); let p = NSPopover(); p.behavior = .transient; p.contentViewController = c; p.contentSize = Glance.size; p.delegate = self; popover = p; AppControl.shared.popoverOpen = true
        if let b = item?.button { p.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); p.contentViewController?.view.window?.makeKey() }
    }
    func popoverDidClose(_ n: Notification) { AppControl.shared.popoverOpen = false }
}

/// The panel under the menu bar dial: six lines and the busiest apps.
final class Glance: Board {
    static let size = CGSize(width: 330, height: 509)
    var onOpen: ((PageID) -> Void)?, onPick: ((Entity) -> Void)?
    private let open = PlateButton("Open Engine Room"), quit = PlateButton("Quit", style: .quiet)
    private var top: [AppGroup] = []
    private var hoverRow = -1 { didSet { if hoverRow != oldValue { needsDisplay = true } } }
    private var area: NSTrackingArea?
    private static let rowTop: CGFloat = 100, step: CGFloat = 34, listTop: CGFloat = 100 + 6 * 34 + 12
    private let dial = TelegraphView()
    override init(frame: NSRect) { super.init(frame: CGRect(origin: .zero, size: Glance.size)); add(open, quit, dial); dial.frame = CGRect(x: 9, y: 7, width: 90, height: 90); open.onPress = { [weak self] in self?.onOpen?(.overview) }; quit.onPress = { NSApp.terminate(nil) } }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); let y = bounds.height - 40; open.frame = CGRect(x: 16, y: y, width: open.fitting, height: 27); quit.frame = CGRect(x: bounds.width - 16 - quit.fitting, y: y, width: quit.fitting, height: 27) }
    override func paint(_ c: CGContext) {
        if !Wall.ready { c.fill(bounds.insetBy(dx: 0, dy: -20), P.ground) }; let s = Store.shared, h = s.host, load = max(h.cpu, h.gpuPresent ? h.gpu.utilization : 0), W = bounds.width
        dial.set(cpu: h.cpu, gpu: h.gpuPresent ? h.gpu.utilization : 0, memory: h.memory.total > 0 ? Float(100 * Double(h.memory.total - h.memory.free - h.memory.cached) / Double(h.memory.total)) : 0)
        c.text(Telegraph.orders[Telegraph.order(load)], Type.din(23), P.ink, x: 110, y: 46)
        c.paragraph(Mimic.sentence(brief: true), Type.text(12), P.dim, in: CGRect(x: 110, y: 53, width: W - 124, height: 36), lines: 2)
        let m = h.memory, used = m.total - m.free - m.cached
        let rows: [(Resource, String, Float, (Int) -> Float)] = [(.cpu, Fmt.whole(h.cpu), 100, { s.at(.cpu, $0) }), (.memory, m.total > 0 ? "\(Fmt.memory(used)) of \(Fmt.fix(Double(m.total) / 1_073_741_824, 0)) GB" : "", Float(max(m.total, 1)), { s.at(.wired, $0) + s.at(.app, $0) + s.at(.compressed, $0) }), (.gpu, Fmt.whole(h.gpu.utilization), 100, { s.at(.gpu, $0) }),
            (.energy, h.totalWatts.isFinite ? Fmt.watts(h.totalWatts) : Fmt.watts(max(h.cpuWatts, 0) + max(h.gpuWatts, 0)), 0, { s.at(.watts, $0) }), (.disk, Fmt.rate(h.diskRead + h.diskWrite), 0, { s.at(.diskRead, $0) + s.at(.diskWrite, $0) }), (.network, Fmt.rate(h.netIn + h.netOut), 0, { s.at(.netIn, $0) + s.at(.netOut, $0) })]
        for (i, r) in rows.enumerated() {
            let y = Glance.rowTop + CGFloat(i) * Glance.step; if hoverRow == i { c.fill(CGRect(x: 8, y: y, width: W - 16, height: Glance.step), radius: 4, P.lift) }
            let f = Type.text(12.5, .medium), b = CGContext.middle(f, y + Glance.step / 2); c.text(r.0.title, f, P.ink, x: 16, y: b); c.text(r.1, Type.digits(12.5), P.ink, x: W - 16, y: b, .right)
            let box = CGRect(x: 84, y: y + 7, width: 104, height: Glance.step - 14), n = min(s.time.count, 90); var peak: Float = r.2; if peak == 0 { peak = r.0 == .energy ? 15 : r.0 == .disk ? 5e6 : 2e5; for k in 0..<n { let v = r.3(k); if v.isFinite { peak = max(peak, v) } } }
            let slot = Panel.draw(c, .slot, box.insetBy(dx: 0, dy: -1)); c.saveGState(); defer { c.restoreGState() }; if slot { c.addPath(CGPath(roundedRect: box.insetBy(dx: 0, dy: -1), cornerWidth: 3, cornerHeight: 3, transform: nil)); c.clip() }
            Plot.strip(c, slot ? box.insetBy(dx: 0, dy: -1) : box, count: n, step: 1.2, top: slot ? peak * 1.12 : peak, P.hue(r.0), Wall.ready ? P.hue(r.0).alpha(P.dark ? 0.26 : 0.2) : (hoverRow == i ? P.plateAlt : P.ground).mixed(P.hue(r.0), 0.18), rich: Panel.ready, r.3)
        }
        var y = Glance.listTop; c.hair(x0: 16, x1: W - 16, y: y - 7, P.rule); top = s.top(.cpu, 5)
        for (i, g) in top.enumerated() { let f = Type.text(12.5), b = CGContext.middle(f, y + 13); if hoverRow == 10 + i { c.fill(CGRect(x: 8, y: y, width: W - 16, height: 26), radius: 4, P.lift) }
            c.icon(g, in: CGRect(x: 16, y: y + 4, width: 17, height: 17), ink: P.dim); let w = c.text(Entity.format(.memory, Float(g.memory)), Type.digits(12), P.dim, x: W - 16, y: b, .right), v = c.text(Entity.format(.cpu, g.steady.cpu), Type.digits(12, .medium), P.ink, x: W - 98, y: b, .right); c.text(g.name, f, P.ink, x: 42, y: b, max: W - 98 - v - 54); _ = w; y += 26 }
        c.hair(x0: 0, x1: W, y: bounds.height - 53, P.rule)
    }
    override func updateTrackingAreas() { super.updateTrackingAreas(); if let a = area { removeTrackingArea(a) }; let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self); addTrackingArea(a); area = a }
    private func row(_ e: NSEvent) -> Int { let y = convert(e.locationInWindow, from: nil).y; if y >= Glance.rowTop && y < Glance.rowTop + 6 * Glance.step { return Int((y - Glance.rowTop) / Glance.step) }; let i = Int(floor((y - Glance.listTop) / 26)); return y >= Glance.listTop && i < top.count ? 10 + i : -1 }
    override func mouseMoved(with e: NSEvent) { hoverRow = row(e) }
    override func mouseExited(with e: NSEvent) { hoverRow = -1 }
    override func mouseUp(with e: NSEvent) { let r = row(e); if r >= 10 { onPick?(top[r - 10]) } else if r >= 0 { onOpen?(.of(Resource(rawValue: r)!)) } }
}

/// The Dock icon's pointer follows the load. Redrawn only when it would visibly move.
final class DockDial {
    private final class Face: NSView {
        var load: Float = 0
        override func draw(_ r: NSRect) { let q = load; if let c = NSGraphicsContext.current?.cgContext, let i = Telegraph.bitmap(256, { Telegraph.icon($0, $1, load: q, plain: true) }) { c.interpolationQuality = .high; c.draw(i, in: bounds) } }
    }
    private var face: Face?, shown: CGFloat = -999, last = 0.0
    init() { sync() }
    func sync() {
        if Settings.dockDial { if face == nil { let f = Face(frame: CGRect(x: 0, y: 0, width: 128, height: 128)); face = f; NSApp.dockTile.contentView = f; shown = -999; tick() } } else if face != nil { face = nil; NSApp.dockTile.contentView = nil; NSApp.dockTile.display() }
    }
    func tick() {
        guard let f = face else { return }; let h = Store.shared.host, load = max(h.cpu, h.gpuPresent ? h.gpu.utilization : 0), a = Telegraph.angle(load), t = CACurrentMediaTime(); if abs(a - shown) < 6 || t - last < 1.9 { return }
        shown = a; last = t; f.load = load; NSApp.dockTile.display()
    }
}

/// Notifications, all off until switched on.
final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Alerts()
    private struct Spell { var began: Double, last: Double, told = false }
    private var spells: [String: Spell] = [:], told: [String: Double] = [:]
    /// Opens the page a message was about.
    var onOpen: ((PageID, String) -> Void)?
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }
    func start() { center?.delegate = self }
    /// Asks macOS for permission the first time one is switched on, and says so when macOS holds them back.
    func allow() {
        center?.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            if !ok { DispatchQueue.main.async { Say.sheet("macOS is holding these messages back", "Allow notifications from Engine Room in System Settings, and it can tell you.", "Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) } } }
        }
    }
    /// Called while something is so. Says it once when it has lasted long enough, and not again until it has stopped and come back.
    /// A lull of under 40 seconds does not count as stopping.
    private func check(_ page: PageID, _ about: String = "", at t: Double, for wait: Double, _ title: @autoclosure () -> String, _ text: @autoclosure () -> String) {
        let id = "\(page.rawValue) \(about)"; var s = spells[id] ?? Spell(began: t, last: t); if t - s.last > 40 { s = Spell(began: t, last: t) }; s.last = t; defer { spells[id] = s }
        guard !s.told, t - s.began >= wait, t - (told[id] ?? -1e9) > 1800 else { return }; s.told = true; told[id] = t; send(id, title(), text(), ["page": page.rawValue, "about": about])
    }
    var send: (String, String, String, [String: Any]) -> Void = { id, title, text, info in
        guard let c = Alerts.shared.center else { return }; let m = UNMutableNotificationContent(); m.title = title; m.body = text; m.userInfo = info; if id.hasPrefix("watch") { m.sound = .default }; c.add(UNNotificationRequest(identifier: id, content: m, trigger: nil))
    }
    func look() { look(Store.shared.host) }
    func look(_ h: HostSample) {
        guard Settings.alertMemory || Settings.alertCPU || Settings.alertHeat || Settings.alertDisk || Settings.alertSilent else { return }; let s = Store.shared, t = h.time
        if Settings.alertMemory, h.memory.pressure >= 4 { check(.memory, at: t, for: 15, "Memory has run out", s.top(.memory, 1).first.map { "\($0.name) holds the most, \(Fmt.memory($0.memory))." } ?? "") }
        if Settings.alertCPU { for g in s.groups where !g.system && g.steady.cpu > 150 { check(.processes, g.name, at: t, for: 600, "\(g.name) has been busy for ten minutes", "It is using \(Fmt.fix(Double(g.steady.cpu) / 100, 1)) cores.") } }
        if Settings.alertSilent { for g in s.groups { if let d = g.silentFor { check(.processes, g.name, at: t, for: 15, "\(g.name) is not responding", "Nothing has got through to it for \(Fmt.duration(max(d, 1))).") } } }
        if Settings.alertHeat, h.thermal >= 2 { check(.energy, at: t, for: 30, "Your Mac is slowing down to stay cool", s.top(.energy, 1).first.map { "\($0.name) is drawing the most power." } ?? "") }
        if Settings.alertDisk, let v = h.volumes.first(where: { $0.mount == "/" }), v.total > 0, Double(v.free) < Double(v.total) * 0.05 { check(.disk, at: t, for: 5, "The startup disk is nearly full", "\(Fmt.storage(v.free)) left of \(Fmt.storage(v.total)).") }
    }
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .list, .sound]) }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let i = r.notification.request.content.userInfo; if r.actionIdentifier == UNNotificationDefaultActionIdentifier, let p = (i["page"] as? Int).flatMap(PageID.init) { onOpen?(p, i["about"] as? String ?? "") }; done()
    }
}

/// A short message on the window in front.
enum Say {
    static func sheet(_ title: String, _ text: String, _ button: String? = nil, _ act: (() -> Void)? = nil) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; if let b = button { a.addButton(withTitle: b); a.addButton(withTitle: "Later") }
        let done: (NSApplication.ModalResponse) -> Void = { if $0 == .alertFirstButtonReturn { act?() } }
        if let w = NSApp.keyWindow ?? NSApp.mainWindow, w.attachedSheet == nil { a.beginSheetModal(for: w, completionHandler: done) } else { done(a.runModal()) }
    }
}
