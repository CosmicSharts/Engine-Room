//  Controls.swift
//  The app's own buttons, tabs and search box. Squared shapes, words instead of badges.

import AppKit

/// Anything that can be pressed.
class Press: Board {
    var onPress: (() -> Void)?
    var enabled = true { didSet { if enabled != oldValue { needsDisplay = true } } }
    private(set) var hover = false { didSet { if hover != oldValue { needsDisplay = true; hoverChanged() } } }
    private(set) var down = false { didSet { if down != oldValue { needsDisplay = true } } }
    var label = "" { didSet { setAccessibilityLabel(label); needsDisplay = true } }
    private var area: NSTrackingArea?
    func hoverChanged() {}
    override init(frame: NSRect) { super.init(frame: frame); setAccessibilityElement(true); setAccessibilityRole(.button) }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self); addTrackingArea(a); area = a
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    override func mouseDown(with e: NSEvent) { if enabled { down = true } }
    override func mouseDragged(with e: NSEvent) { if enabled { down = bounds.contains(convert(e.locationInWindow, from: nil)) } }
    override func mouseUp(with e: NSEvent) { let hit = down; down = false; if hit && enabled { onPress?() } }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func accessibilityPerformPress() -> Bool { if enabled { onPress?() }; return enabled }
    override var acceptsFirstResponder: Bool { enabled && NSApp.isFullKeyboardAccessEnabled }
    override func keyDown(with e: NSEvent) { if e.charactersIgnoringModifiers == " " { onPress?() } else { super.keyDown(with: e) } }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill() }
    override var focusRingMaskBounds: NSRect { bounds }
}

final class PlateButton: Press {
    enum Style { case plate, quiet, danger, solid }
    var style = Style.plate { didSet { needsDisplay = true } }
    var glyph: String? { didSet { needsDisplay = true } }
    var size: CGFloat = 12.5
    /// Something that is on or off has a tick box in place of a key.
    var ticked: (() -> Bool)? { didSet { setAccessibilityRole(ticked == nil ? .button : .checkBox); needsDisplay = true } }
    override func accessibilityValue() -> Any? { ticked.map { $0() ? 1 : 0 } }
    convenience init(_ title: String, glyph: String? = nil, style: Style = .plate, _ action: (() -> Void)? = nil) {
        self.init(); label = title; self.glyph = glyph; self.style = style; onPress = action
    }
    private var face: Face { Type.text(size, .medium) }
    var fitting: CGFloat { (label.isEmpty ? 0 : ceil(Ink.width(label, face))) + (glyph == nil ? 0 : label.isEmpty ? 16 : 20) + (style == .quiet ? 12 : 24) }
    /// Too narrow for words: the symbol stands alone and the words move to the tooltip.
    static let bareWidth: CGFloat = 34
    override var bleed: CGFloat { ticked != nil ? 9 : style == .plate || style == .danger ? 8 : 0 }
    private var bare: Bool { label.isEmpty || (glyph != nil && bounds.width <= PlateButton.bareWidth) }
    override func setFrameSize(_ n: NSSize) { super.setFrameSize(n); let t = bare && !label.isEmpty ? label : nil; if toolTip != t { toolTip = t } }
    override func paint(_ c: CGContext) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5), on = enabled
        if let v = ticked {
            let w = bare ? 15 : 23 + Ink.width(label, Type.text(size)), x = bare ? (bounds.width - w) / 2 : bounds.width - w - 6
            Panel.tick(c, CGRect(x: x.rounded(), y: (bounds.midY - 7.5).rounded(), width: 15, height: 15), v(), hover: hover); if !bare { c.text(label, Type.text(size), P.ink, x: x.rounded() + 23, y: CGContext.middle(Type.text(size), bounds.midY)) }; return
        }
        switch style {
        case .plate, .danger:
            if Panel.draw(c, down ? .pressed : .key, bounds.insetBy(dx: 2, dy: 2)) { if hover && on && !down { c.fill(bounds.insetBy(dx: 3, dy: 3), radius: 3, P.ink.alpha(0.045)) }; break }
            c.fill(r, radius: 4, down ? P.selectionIdle : hover && on ? P.plateAlt.mixed(P.selectionIdle, 0.5) : P.plate); c.stroke(r, radius: 4, P.rule)
        case .solid: c.fill(r, radius: 4, down ? P.enamelDeep : P.selection)
        case .quiet: if hover && on || down { c.fill(r, radius: 4, down ? P.ink.alpha(0.12) : P.lift) }
        }
        let ink = !on ? P.faint : style == .danger ? P.critical : style == .solid ? P.selectionInk : P.ink
        let w = bare ? 0 : Ink.width(label, face), g: CGFloat = glyph == nil ? 0 : bare ? 14 : 20
        var x = (bounds.width - w - g) / 2
        if let n = glyph { Glyph.draw(c, n, center: CGPoint(x: x + 7, y: bounds.midY), size: size, ink, .medium); x += g }
        if !bare { c.text(label, face, ink, x: x, y: CGContext.middle(face, bounds.midY)) }
    }
}

/// A row of words; the chosen one is underlined.
final class Tabs: Board {
    private final class Item: Press {
        var chosen = false { didSet { needsDisplay = true; setAccessibilityValue(chosen ? 1 : 0) } }
        var pad: CGFloat = 18
        override func paint(_ c: CGContext) {
            let f = Type.text(12.5, chosen ? .semibold : .regular)
            c.text(label, f, chosen || hover ? P.ink : P.dim, x: bounds.midX, y: CGContext.middle(f, bounds.midY), .center)
            if chosen { c.fill(CGRect(x: pad / 2 - 1, y: bounds.maxY - 2, width: bounds.width - pad + 2, height: 2), P.ink) }
        }
    }
    private var items: [Item] = []
    var onChange: ((Int) -> Void)?
    var selected = 0 { didSet { for (i, t) in items.enumerated() { t.chosen = i == selected } } }
    convenience init(_ titles: [String], selected: Int = 0, _ change: ((Int) -> Void)? = nil) {
        self.init(); onChange = change; setAccessibilityRole(.radioGroup)
        for (i, t) in titles.enumerated() {
            let b = Item(); b.label = t; b.setAccessibilityRole(.radioButton)
            b.onPress = { [weak self] in guard let s = self, s.selected != i else { return }; s.selected = i; s.onChange?(i) }
            items.append(b); addSubview(b)
        }
        self.selected = selected; items.enumerated().forEach { $1.chosen = $0 == selected }
    }
    var fitting: CGFloat { items.reduce(0) { $0 + ceil(Ink.width($1.label, Type.text(12.5, .semibold))) + 18 } }
    override func layout() {
        super.layout(); var x: CGFloat = 0; let over = fitting - bounds.width, pad = over > 0 && !items.isEmpty ? max(8, floor(18 - over / CGFloat(items.count))) : 18      // a little closer together where there is not room for all
        for t in items { let w = ceil(Ink.width(t.label, Type.text(12.5, .semibold))) + pad; t.pad = pad; t.frame = CGRect(x: x, y: 0, width: w, height: bounds.height); x += w }
    }
}

final class SearchBox: Board, NSTextFieldDelegate {
    let field = NSTextField()
    private let clear = PlateButton("", glyph: "xmark", style: .quiet)
    var onChange: ((String) -> Void)?, onDown: (() -> Void)?
    private var focused = false { didSet { needsDisplay = true } }
    override var bleed: CGFloat { 8 }
    private var hint = "", brief = false
    var text: String { get { field.stringValue } set { field.stringValue = newValue; clear.isHidden = newValue.isEmpty } }
    convenience init(_ h: String) {
        self.init(); hint = h
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none; field.font = .systemFont(ofSize: 12.5); field.delegate = self
        field.cell?.isScrollable = true; field.cell?.usesSingleLineMode = true; field.lineBreakMode = .byTruncatingTail
        field.setAccessibilityLabel(hint)
        clear.size = 9; clear.isHidden = true; clear.label = ""; clear.setAccessibilityLabel("Clear search")
        clear.onPress = { [weak self] in self?.text = ""; self?.onChange?("") }
        add(field, clear); restyle()
    }
    override func restyle() {
        field.textColor = P.ink.ns
        field.placeholderAttributedString = NSAttributedString(string: brief ? "Search" : hint, attributes: [.foregroundColor: P.faint.ns, .font: NSFont.systemFont(ofSize: 12.5)])
    }
    override func layout() {
        super.layout()
        field.frame = CGRect(x: 26, y: (bounds.height - 17) / 2, width: bounds.width - 50, height: 17); clear.frame = CGRect(x: bounds.width - 23, y: 4, width: 19, height: bounds.height - 8)
        let b = Ink.width(hint, Type.text(12.5)) > field.frame.width - 5; if b != brief { brief = b; restyle() }      // a hint cut in half helps nobody
    }
    override func paint(_ c: CGContext) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        if Panel.draw(c, .slot, bounds.insetBy(dx: 3, dy: 3)) { if focused { c.stroke(bounds.insetBy(dx: 3, dy: 3), radius: 3, P.brass, width: 2) } }
        else { c.fill(r, radius: 4, P.plate); c.stroke(focused ? r.insetBy(dx: 0.5, dy: 0.5) : r, radius: 4, focused ? P.brass : P.rule, width: focused ? 2 : 1) }
        Glyph.draw(c, "magnifyingglass", center: CGPoint(x: 15, y: bounds.midY), size: 11.5, P.dim, .medium)
    }
    func focus() { window?.makeFirstResponder(field); field.currentEditor()?.selectAll(nil) }
    func controlTextDidBeginEditing(_ n: Notification) { focused = true }
    func controlTextDidEndEditing(_ n: Notification) { focused = false }
    func controlTextDidChange(_ n: Notification) { clear.isHidden = text.isEmpty; onChange?(text) }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(NSResponder.cancelOperation(_:)) { if text.isEmpty { window?.makeFirstResponder(nil) } else { text = ""; onChange?("") }; return true }
        if s == #selector(NSResponder.moveDown(_:)) || s == #selector(NSResponder.insertNewline(_:)) { onDown?(); return true }
        return false
    }
    override func mouseDown(with e: NSEvent) { focus() }
}

/// A heading with an optional note on the right, over a thin rule.
enum Head {
    static let height: CGFloat = 30
    static func draw(_ c: CGContext, _ title: String, _ note: String = "", in r: CGRect) {
        let f = Type.din(15)
        let w = c.text(title, f, P.ink, x: r.minX, y: r.minY + 17)
        if !note.isEmpty { c.text(note, Type.text(11.5), P.dim, x: r.maxX, y: r.minY + 17, .right, max: r.width - w - 16) }
        c.hair(x0: r.minX, x1: r.maxX, y: r.minY + 25, P.rule)
    }
}

/// Label and value pairs, one per line, in as many columns as fit.
final class Facts: Board {
    struct Fact { var label: String, value: String, note = "" }
    var items: [Fact] = [] { didSet { needsDisplay = true } }
    var columns = 1 { didSet { needsDisplay = true } }
    var title = "", rowHeight: CGFloat = 25
    var height: CGFloat { (title.isEmpty ? 0 : Head.height) + ceil(CGFloat(items.count) / CGFloat(columns)) * rowHeight }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground)
        var top: CGFloat = 0
        if !title.isEmpty { Head.draw(c, title, in: bounds); top = Head.height }
        let gap: CGFloat = 28, w = (bounds.width - gap * CGFloat(columns - 1)) / CGFloat(columns), rows = Int(ceil(Double(items.count) / Double(columns)))
        let lf = Type.text(12), vf = Type.digits(12, .medium)
        for (i, f) in items.enumerated() {
            let col = CGFloat(i / max(rows, 1)), row = CGFloat(i % max(rows, 1)), x = col * (w + gap), y = top + row * rowHeight
            let base = CGContext.middle(lf, y + rowHeight / 2)
            let vw = c.text(f.value, vf, P.ink, x: x + w, y: base, .right, max: w * 0.68)
            let lw = c.text(f.label, lf, P.dim, x: x, y: base, max: w - vw - 12)
            if !f.note.isEmpty, Ink.width(f.note, Type.text(11)) <= w - vw - lw - 20 { c.text(f.note, Type.text(11), P.faint, x: x + lw + 8, y: base) }
            if Int(row) < rows - 1 { c.hair(x0: x, x1: x + w, y: y + rowHeight - 1, P.ruleSoft) }
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { (title.isEmpty ? "" : title + ". ") + items.map { "\($0.label): \($0.value)" }.joined(separator: ". ") }
}

/// A scroll view that lets its content be as tall as it needs, with quiet scrollers.
final class Scroller: NSScrollView {
    init(_ content: NSView) {
        super.init(frame: .zero)
        documentView = content; hasVerticalScroller = true; autohidesScrollers = true; scrollerStyle = .overlay
        drawsBackground = false; contentView.drawsBackground = false; borderType = .noBorder; automaticallyAdjustsContentInsets = false
        verticalScrollElasticity = .allowed; horizontalScrollElasticity = .none; contentView.postsBoundsChangedNotifications = true
        let n = NotificationCenter.default; n.addObserver(self, selector: #selector(wake), name: NSView.boundsDidChangeNotification, object: contentView)
        n.addObserver(self, selector: #selector(begun), name: NSScrollView.willStartLiveScrollNotification, object: self); n.addObserver(self, selector: #selector(ended), name: NSScrollView.didEndLiveScrollNotification, object: self)
    }
    /// What has been scrolled away is not drawn until it is about to come back. While the page is being scrolled all of it is.
    private(set) var moving = false
    @objc private func begun() { moving = true; wake() }
    @objc private func ended() { moving = false }
    @objc func wake() { func go(_ v: NSView) { (v as? Board)?.wake(); v.subviews.forEach(go) }; documentView.map(go) }
    required init?(coder: NSCoder) { fatalError() }
}
