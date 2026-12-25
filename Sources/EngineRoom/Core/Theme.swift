//  Theme.swift
//  Colours, type and measurements. One palette is current at a time; views read `P`.

import AppKit

enum Resource: Int, CaseIterable {
    case cpu, memory, gpu, energy, disk, network
    var title: String { ["CPU", "Memory", "GPU", "Energy", "Disk", "Network"][rawValue] }
}

extension CGColor {
    static func hex(_ v: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
    }
    func alpha(_ a: CGFloat) -> CGColor { copy(alpha: a) ?? self }
    var ns: NSColor { NSColor(cgColor: self) ?? .labelColor }
    /// A solid colour part of the way towards another.
    func mixed(_ other: CGColor, _ t: CGFloat) -> CGColor {
        guard let a = components, let b = other.components, a.count >= 3, b.count >= 3 else { return self }
        return CGColor(srgbRed: a[0] + (b[0] - a[0]) * t, green: a[1] + (b[1] - a[1]) * t, blue: a[2] + (b[2] - a[2]) * t, alpha: 1)
    }
}

final class Palette {
    let dark: Bool
    let ground, sidebar, plate, plateAlt, well, ink, dim, faint, rule, ruleSoft: CGColor
    let selection, selectionInk, selectionDim, selectionIdle: CGColor
    let brass, brassLight, brassDeep, enamel, enamelDeep, cream: CGColor
    let critical, warning, good: CGColor
    let lift: CGColor           // what lies under the pointer: a little more light on it
    let hue: [CGColor]          // by Resource
    let area: [CGColor]         // the same hues as a solid wash on the ground
    let memory: [CGColor]       // wired, apps, compressed, cached: hardest to free first

    init(dark: Bool) {
        self.dark = dark
        func c(_ l: UInt32, _ d: UInt32) -> CGColor { .hex(dark ? d : l) }
        ground = c(0xE4ECE5, 0x0E1815); sidebar = c(0xD3DFD6, 0x0A1310)
        plate = c(0xF4F7F1, 0x15231E); plateAlt = c(0xEBF1EA, 0x1B2C26); well = c(0xD5E0D7, 0x0A1210)
        ink = c(0x13221D, 0xE0EAE4); dim = c(0x4C5F56, 0x97AAA0); faint = c(0x6E8077, 0x6B7F75)
        rule = c(0xBDCCC2, 0x25382F); ruleSoft = c(0xD0DBD2, 0x1C2C26)
        selection = c(0x214A3E, 0x2A5145); selectionInk = .hex(0xF3F8F4); selectionDim = .hex(0xB6CDC3); selectionIdle = c(0xCBD9CF, 0x20332C)
        brass = c(0xB58A3A, 0xCFA550); brassLight = c(0xE7CD8D, 0xF0D898); brassDeep = c(0x7A5A20, 0x6E5220)
        enamel = c(0x1F4F40, 0x1B4437); enamelDeep = c(0x143A2F, 0x102E25); cream = .hex(0xF4ECD8)
        lift = .hex(0xFFFFFF, dark ? 0.055 : 0.42); critical = c(0xC0221B, 0xFF7A6B); warning = c(0x8A5A00, 0xF0B84A); good = c(0x1E7A4A, 0x57C492)
        hue = (dark ? [0xF76A45, 0x3F7DBE, 0xA883F2, 0xB9931C, 0xA8505F, 0x40B081] : [0xE5481A, 0x2E80C4, 0x6A3DA6, 0xAE7A22, 0x9E1C46, 0x2A9663]).map { .hex($0) }
        memory = (dark ? [0xA9CDEC, 0x6FA6DA, 0x3F7DBE, 0x2A5684] : [0x143F66, 0x2874B2, 0x518DC7, 0x7EA9D2]).map { .hex($0) }
        let base = ground; area = hue.map { base.mixed($0, dark ? 0.2 : 0.16) }
    }
    static let day = Palette(dark: false), night = Palette(dark: true)
    func hue(_ r: Resource) -> CGColor { hue[r.rawValue] }
    func area(_ r: Resource) -> CGColor { area[r.rawValue] }
    /// The second of a pair, such as written beside read: the same hue, further from the ground.
    func deep(_ r: Resource) -> CGColor { hue(r).mixed(ink, dark ? 0.62 : 0.56) }
    /// The sheet that stands behind another: the same hue with less light on it, so that by night nothing outshines what is in front.
    func behind(_ r: Resource) -> CGColor { dark ? hue(r).mixed(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), 0.35) : deep(r) }
}

/// The palette in use. Main thread only.
var P = Palette.day

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// Flipped, layer-backed view that paints itself in one go.
class Board: NSView, Pictured {
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay; layerContentsPlacement = .topLeft
    }
    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func setFrameSize(_ s: NSSize) { let old = frame.size; super.setFrameSize(s); if old != s { needsDisplay = true } }
    private lazy var slate = Slate()
    private var solid = false, skin: CALayer?
    /// How far beyond its own edge a view may draw, for the shadow of what stands in it.
    var bleed: CGFloat { 0 }
    /// A layer of the view's own that its drawing goes on top of.
    var under: CALayer? { nil }
    func paint(_ c: CGContext) {}
    /// Covers the whole view in one colour before anything else is drawn on it. Where that colour is the wall's own there is a real wall behind.
    func wipe(_ c: CGContext, _ color: CGColor) { if Wall.ready && (color === P.ground || color === P.sidebar) { return }; c.fill(bounds, color); solid = true }
    /// A view that only holds others needs no picture of its own, just a colour behind them.
    var isHolder: Bool { type(of: self) == Board.self }
    var ground: CGColor? { nil }
    override var wantsUpdateLayer: Bool { true }
    /// Whether it has been scrolled out of sight, with a little to spare.
    private var away: Bool { guard let s = enclosingScrollView as? Scroller, !s.moving else { return false }; return !s.contentView.bounds.insetBy(dx: 0, dy: -100).intersects(convert(bounds, to: s.contentView)) }
    private var stale = false
    func wake() { if stale && !away { stale = false; needsDisplay = true } }
    override func updateLayer() {
        if isHolder { layer?.backgroundColor = ground; return }; if isHiddenOrHasHiddenAncestor { return }; if away { stale = true; return }; stale = false
        func show() {
            let s = window?.backingScaleFactor ?? 2, b = Wall.ready ? bleed : 0, u = under; if b == 0 && u == nil { if skin != nil { skin?.removeFromSuperlayer(); skin = nil }; slate.show(in: layer, bounds.size, scale: s) { solid = false; paint($0); return solid }; return }
            let l = skin ?? CALayer(); if skin == nil { slate.drop(layer); if let u { layer?.insertSublayer(l, above: u) } else { layer?.insertSublayer(l, at: 0) }; skin = l }; CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
            l.frame = bounds.insetBy(dx: -b, dy: -b); slate.show(in: l, l.bounds.size, scale: s) { $0.translateBy(x: b, y: b); paint($0); return false }
        }
        if Stopwatch.on { Stopwatch.cost("\(type(of: self))", show) } else { show() }
    }
    func dropPicture() { if !isHolder { slate.drop(skin ?? layer) } }
    override func viewDidHide() { super.viewDidHide(); dropPicture() }
    override func viewDidUnhide() { super.viewDidUnhide(); needsDisplay = true }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsDisplay = true }
    /// Every colour here is plain sRGB. Saying so halves the memory of whatever AppKit still draws itself.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); guard let w = window else { dropPicture(); return }
        needsDisplay = true; if w.colorSpace != .sRGB { w.colorSpace = .sRGB }
    }
    /// Called when the palette changes, after which the view is redrawn.
    func restyle() {}
}

extension NSView {
    func restyleTree() {
        (self as? Board)?.restyle()
        needsDisplay = true
        subviews.forEach { $0.restyleTree() }
    }
    func add(_ views: NSView...) { views.forEach(addSubview) }
}

extension CGContext {
    func fill(_ r: CGRect, _ color: CGColor) { setFillColor(color); fill(r) }
    func fill(_ r: CGRect, radius: CGFloat, _ color: CGColor) {
        setFillColor(color); addPath(CGPath(roundedRect: r, cornerWidth: min(radius, r.width / 2), cornerHeight: min(radius, r.height / 2), transform: nil)); fillPath()
    }
    func stroke(_ r: CGRect, radius: CGFloat, _ color: CGColor, width: CGFloat = 1) {
        setStrokeColor(color); setLineWidth(width)
        addPath(CGPath(roundedRect: r, cornerWidth: min(radius, r.width / 2), cornerHeight: min(radius, r.height / 2), transform: nil)); strokePath()
    }
    /// A fine line. On the real wall it is scored into the coat: dark along the side towards the light, with a glint along the other.
    func hair(x0: CGFloat, x1: CGFloat, y: CGFloat, _ color: CGColor) {
        guard Wall.ready else { fill(CGRect(x: x0, y: y, width: x1 - x0, height: 1), color); return }
        fill(CGRect(x: x0, y: y, width: x1 - x0, height: 0.5), P.dark ? .hex(0, 0.55) : color.mixed(P.ink, 0.16)); fill(CGRect(x: x0, y: y + 0.5, width: x1 - x0, height: 0.5), P.dark ? color.mixed(P.dim, 0.10) : .hex(0xFFFFFF, 0.72))
    }
    func hair(y0: CGFloat, y1: CGFloat, x: CGFloat, _ color: CGColor) {
        guard Wall.ready else { fill(CGRect(x: x, y: y0, width: 1, height: y1 - y0), color); return }
        fill(CGRect(x: x, y: y0, width: 0.5, height: y1 - y0), P.dark ? .hex(0, 0.55) : color.mixed(P.ink, 0.16)); fill(CGRect(x: x + 0.5, y: y0, width: 0.5, height: y1 - y0), P.dark ? color.mixed(P.dim, 0.10) : .hex(0xFFFFFF, 0.72))
    }
}

@inline(__always) func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { min(max(v, lo), hi) }
var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
