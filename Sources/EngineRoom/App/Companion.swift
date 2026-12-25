//  Companion.swift
//  A small dial that stays on top of other windows, for keeping an eye on a long job while doing something else.

import AppKit

final class Companion: NSObject, NSWindowDelegate {
    static let size = CGSize(width: 188, height: 258)
    private unowned let app: AppDelegate
    private var panel: NSPanel?, face: Face?
    init(_ a: AppDelegate) { app = a; super.init(); sync() }
    func sync() {
        if !Settings.companion { panel?.orderOut(nil); panel = nil; face = nil; AppControl.shared.companionVisible = false; return }; if panel != nil { return }
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: Companion.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false), f = Face()
        p.level = .floating; p.isFloatingPanel = true; p.hidesOnDeactivate = false; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; p.isMovableByWindowBackground = true; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.isReleasedWhenClosed = false; p.title = "Engine Room dial"; p.delegate = self
        f.onOpen = { [weak self] in self?.app.showWindow() }; p.contentView = OnWall(f, radius: 12); panel = p; face = f
        if !p.setFrameUsingName("Companion"), let s = NSScreen.main?.visibleFrame { p.setFrameOrigin(CGPoint(x: s.maxX - Companion.size.width - 18, y: s.maxY - Companion.size.height - 18)) }
        p.setFrameAutosaveName("Companion"); p.orderFrontRegardless(); AppControl.shared.companionVisible = true; tick()
    }
    func tick() { if AppControl.shared.companionVisible { face?.tick() } }
    func restyle() { face?.superview?.restyleTree() }
    /// Covered, on another space or with the screen asleep, it need not be kept up.
    func windowDidChangeOcclusionState(_ n: Notification) { AppControl.shared.companionVisible = panel?.occlusionState.contains(.visible) ?? false }

    final class Face: Board {
        private let dial = TelegraphView(); private var inside = false { didSet { if inside != oldValue { needsDisplay = true } } }
        var onOpen: (() -> Void)?
        override init(frame: NSRect) { super.init(frame: CGRect(origin: .zero, size: Companion.size)); addSubview(dial); dial.frame = CGRect(x: 13, y: 8, width: 162, height: 162); setAccessibilityElement(true); setAccessibilityRole(.group) }
        required init?(coder: NSCoder) { fatalError() }
        private var used: Float { let m = Store.shared.host.memory; return m.total > 0 ? Float(100 * Double(m.total - m.free - m.cached) / Double(m.total)) : 0 }
        func tick() { let h = Store.shared.host; dial.set(cpu: h.cpu, gpu: h.gpuPresent ? h.gpu.utilization : 0, memory: used); needsDisplay = true }
        override func paint(_ c: CGContext) {
            if !Wall.ready { c.fill(bounds, radius: 12, P.ground); c.stroke(bounds.insetBy(dx: 0.5, dy: 0.5), radius: 11.5, P.rule) }; let h = Store.shared.host, W = bounds.width, load = max(h.cpu, h.gpuPresent ? h.gpu.utilization : 0), order = Telegraph.orders[Telegraph.order(load)]
            c.text(order, Type.din(19), P.ink, x: W / 2, y: 189, .center); c.text(Store.shared.top(h.gpuPresent && h.gpu.utilization > h.cpu ? .gpu : .cpu, 1).first?.name ?? "", Type.text(11.5), P.dim, x: W / 2, y: 206, .center, max: W - 28)
            let key = [(Resource.cpu, h.cpu), (.gpu, h.gpu.utilization), (.memory, used)], step = (W - 24) / 3
            for (i, (r, v)) in key.enumerated() {
                let x = 12 + step * (CGFloat(i) + 0.5), t = Fmt.whole(v), f = Type.din(14), w = Ink.width(t, f) + 12, x0 = x - w / 2, p = CGMutablePath(); p.move(to: CGPoint(x: x0, y: 224)); p.addLine(to: CGPoint(x: x0 + 8, y: 224)); p.addLine(to: CGPoint(x: x0 + 4, y: 230.5)); p.closeSubpath(); c.addPath(p); c.setFillColor(P.hue(r)); c.fillPath()
                c.text(t, f, P.ink, x: x0 + 12, y: 232); c.text(r == .memory ? "Memory" : r.title, Type.text(10.5), P.dim, x: x, y: 246, .center)
            }
            if inside { Glyph.draw(c, "xmark", center: CGPoint(x: W - 15, y: 15), size: 9, P.dim, .semibold) }; setAccessibilityLabel("Engine Room dial, \(order)")
        }
        override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)) }
        override func mouseEntered(with e: NSEvent) { inside = true }
        override func mouseExited(with e: NSEvent) { inside = false }
        override func mouseDown(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); if p.x > bounds.width - 28 && p.y < 28 { Settings.companion = false } else if e.clickCount == 2 { onOpen?() } else { window?.performDrag(with: e) } }
        override func menu(for e: NSEvent) -> NSMenu? { let m = NSMenu(); m.addItem(MenuItem("Open Engine Room") { [weak self] in self?.onOpen?() }); m.addItem(.separator()); m.addItem(MenuItem("Put the Small Dial Away") { Settings.companion = false }); return m }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    }
}
