//  DataTable.swift
//  A native table whose rows each paint themselves in one go. Keyboard, selection, resizing and
//  accessibility come from NSTableView; there are no per-cell views to lay out.

import AppKit

enum SortKey: Comparable { case number(Double), text(String)
    static func < (a: SortKey, b: SortKey) -> Bool {
        switch (a, b) {
        case let (.number(x), .number(y)): x < y
        case let (.text(x), .text(y)): x < y                 // callers pass lower case
        case (.number, .text): true
        default: false
        }
    }
}

struct Cell {
    enum Tone { case normal, strong, dim, faint, alert }
    var text: String, tone = Tone.normal
    init(_ t: String, _ tone: Tone = .normal) { text = t; self.tone = tone }
}

struct Column<Row> {
    let id: String, title: String
    var width: CGFloat, minWidth: CGFloat = 40
    var align = Align.right
    var cell: (Row) -> Cell = { _ in Cell("") }
    var key: (Row) -> SortKey
    /// Background shading, 0...1, in a resource's colour.
    var heat: ((Row) -> CGFloat)?
    var resource: Resource?
    /// Replaces the plain text. Arguments: context, cell rectangle, row, ink, dimmed ink, selected.
    var draw: ((CGContext, CGRect, Row, CGColor, CGColor, Bool) -> Void)?
    var total: (() -> String)?
    var help = ""
    var ascendingFirst = false
    /// How much wider it may get when the table has room to spare.
    var grow: CGFloat = 0
}

final class PaintRow: NSTableRowView, Pictured {
    var index = -1
    var painter: ((PaintRow, CGContext) -> Void)?
    var spoken: ((Int) -> String)?
    var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { !Wall.ready }
    override var allowsVibrancy: Bool { false }
    override var isSelected: Bool { didSet { if isSelected != oldValue { needsDisplay = true } } }
    private let slate = Slate()
    /// While the window is being pulled: how much narrower than itself a row is drawn, and a plain spot in it that may be stretched to make up for that.
    var give: (() -> (less: CGFloat, at: CGFloat)?)?
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        if isHiddenOrHasHiddenAncestor { return }; let g = Slate.hurry ? give?() : nil, size = CGSize(width: bounds.width - (g?.less ?? 0), height: bounds.height), spot = g.map { CGRect(x: $0.at / size.width, y: 0, width: 1 / size.width, height: 1) } ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        Stopwatch.cost("rows") { slate.show(in: layer, size, scale: window?.backingScaleFactor ?? 2) { painter?(self, $0); return !Wall.ready } }; if layer?.contentsCenter != spot { layer?.contentsCenter = spot }
    }
    func dropPicture() { slate.drop(layer) }
    override func viewDidHide() { super.viewDidHide(); dropPicture() }
    override func viewDidUnhide() { super.viewDidUnhide(); needsDisplay = true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { dropPicture() } else { needsDisplay = true } }
    override func drawSelection(in r: NSRect) {}
    override func drawBackground(in r: NSRect) {}
    override func drawSeparator(in r: NSRect) {}
    override func accessibilityLabel() -> String? { spoken?(index) }
}

final class KeyTable: NSTableView {
    var onKey: ((NSEvent) -> Bool)?, onMenu: ((Int) -> NSMenu?)?, onHover: ((Int) -> Void)?, onClickAt: ((Int, CGPoint) -> Bool)?
    var onFocus: (() -> Void)?
    private(set) var lastMove = 0.0
    private(set) var inside = false
    /// Set when drawing pictures, where no window ever has the keyboard.
    static var posing = false
    /// True while the keyboard acts on this table.
    var hasKeys: Bool { KeyTable.posing || (window?.isKeyWindow == true && window?.firstResponder === self) }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }             // one click on a busy row, wherever you were
    override func becomeFirstResponder() -> Bool { DispatchQueue.main.async { [weak self] in self?.onFocus?() }; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { DispatchQueue.main.async { [weak self] in self?.onFocus?() }; return super.resignFirstResponder() }
    private var area: NSTrackingArea?
    override func keyDown(with e: NSEvent) { if onKey?(e) != true { super.keyDown(with: e) } }
    override func menu(for e: NSEvent) -> NSMenu? {
        let r = row(at: convert(e.locationInWindow, from: nil)); guard r >= 0 else { return nil }
        if !selectedRowIndexes.contains(r) { selectRowIndexes([r], byExtendingSelection: false) }
        window?.makeFirstResponder(self); return onMenu?(r)
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), r = row(at: p)
        if r >= 0, onClickAt?(r, p) == true { return }
        super.mouseDown(with: e)
        if r < 0 { deselectAll(nil) }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self); addTrackingArea(a); area = a
    }
    override func mouseMoved(with e: NSEvent) { lastMove = CACurrentMediaTime(); inside = true; onHover?(row(at: convert(e.locationInWindow, from: nil))) }
    override func mouseEntered(with e: NSEvent) { inside = true }
    override func mouseExited(with e: NSEvent) { inside = false; onHover?(-1) }
    override var mouseDownCanMoveWindow: Bool { false }
    override func drawGrid(inClipRect r: NSRect) {}
    override func drawBackground(inClipRect r: NSRect) {}                        // the page behind has the colour
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
}

final class TableHead: NSTableHeaderView, Pictured {
    var paintHead: ((CGContext) -> Void)?, columnMenu: (() -> NSMenu?)?
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }                                         // rows pass beneath it
    override var allowsVibrancy: Bool { false }                                  // or macOS lays a grey film over it in the dark
    private let slate = Slate()
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { if !isHiddenOrHasHiddenAncestor { slate.show(in: layer, bounds.size, scale: window?.backingScaleFactor ?? 2) { paintHead?($0); return true } } }
    func dropPicture() { slate.drop(layer) }
    override func viewDidHide() { super.viewDidHide(); dropPicture() }
    override func viewDidUnhide() { super.viewDidUnhide(); needsDisplay = true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { dropPicture() } else { needsDisplay = true } }
    override func menu(for e: NSEvent) -> NSMenu? { columnMenu?() }
}

final class DataTable<Row>: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let table = KeyTable(), scroll = NSScrollView(), head = TableHead()
    private(set) var rows: [Row] = []
    private(set) var columns: [Column<Row>]
    private var byID: [String: Column<Row>] = [:]
    let identify: (Row) -> Int64
    var rowHeight: CGFloat = 25 { didSet { table.rowHeight = rowHeight } }
    /// Room kept clear at the right for the scroller, so that rows end where the page's margin does.
    var gutter: CGFloat = 0 { didSet { fit() } }
    private(set) var sortID: String, ascending: Bool
    var onSort: (() -> Void)?, onSelect: (([Row]) -> Void)?, onOpen: ((Row) -> Void)?, onDelete: (([Row]) -> Void)?, onExpand: ((Row, Bool) -> Void)?, onType: ((String) -> Void)?
    var menuFor: (([Row]) -> NSMenu?)?
    var onClickAt: ((Row, CGPoint, CGRect) -> Bool)?
    var onColumns: (([String]) -> Void)?
    /// Columns given up, in this order, when there is not enough room.
    var droppable: [String] = []
    var emptyText = "Nothing to show"
    /// Extra dimming for rows that are secondary, such as children of an app.
    var isFaded: ((Row) -> Bool)?
    private var selected = Set<Int64>(), quiet = false, hoverRow = -1
    private let empty = EmptyNote()
    private final class EmptyNote: Board { var text = ""; override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func paint(_ c: CGContext) { c.text(text, Type.text(13), P.dim, x: bounds.midX, y: 24, .center) } }

    init(_ cols: [Column<Row>], visible: [String]? = nil, sort: String, ascending: Bool = false, autosave: String? = nil, id: @escaping (Row) -> Int64) {
        columns = cols; identify = id; sortID = sort; self.ascending = ascending
        super.init(frame: .zero)
        wantsLayer = true
        for c in cols { byID[c.id] = c }
        let show = visible.map { v in v.compactMap { byID[$0] } } ?? cols
        for c in show { table.addTableColumn(make(c)) }
        table.dataSource = self; table.delegate = self
        table.style = .plain; table.intercellSpacing = .zero; table.rowHeight = rowHeight; table.gridStyleMask = []; table.focusRingType = .none; table.selectionHighlightStyle = .none      // rows paint their own
        table.allowsMultipleSelection = true; table.allowsColumnReordering = true; table.allowsColumnResizing = true; table.allowsTypeSelect = false
        table.columnAutoresizingStyle = .noColumnAutoresizing; table.usesAutomaticRowHeights = false; table.backgroundColor = .clear
        head.frame = CGRect(x: 0, y: 0, width: 100, height: cols.contains { $0.total != nil } ? 46 : 27); table.headerView = head; table.cornerView = nil
        head.paintHead = { [weak self] in self?.paintHead($0) }
        head.columnMenu = { [weak self] in self?.columnsMenu() }
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = false; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false; scroll.borderType = .noBorder; scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll); empty.isHidden = true; addSubview(empty)
        table.target = self; table.doubleAction = #selector(open(_:))
        table.onKey = { [weak self] in self?.key($0) ?? false }
        table.onMenu = { [weak self] _ in guard let s = self else { return nil }; return s.menuFor?(s.selection) }
        table.onHover = { [weak self] in self?.hover($0) }
        table.onFocus = { [weak self] in self?.focusMoved() }
        table.onClickAt = { [weak self] r, p in guard let s = self, let f = s.onClickAt, r < s.rows.count else { return false }; return f(s.rows[r], p, s.table.rect(ofRow: r)) }
        NotificationCenter.default.addObserver(self, selector: #selector(columnsMoved(_:)), name: NSTableView.columnDidMoveNotification, object: table)
        NotificationCenter.default.addObserver(self, selector: #selector(columnsResized(_:)), name: NSTableView.columnDidResizeNotification, object: table)
        if let a = autosave { table.autosaveName = a; table.autosaveTableColumns = true }
    }
    required init?(coder: NSCoder) { fatalError() }
    private func make(_ c: Column<Row>) -> NSTableColumn {
        let t = NSTableColumn(identifier: .init(c.id)); t.title = c.title; t.width = c.width; t.minWidth = c.minWidth; t.maxWidth = 2000
        t.headerToolTip = c.help.isEmpty ? nil : c.help; t.resizingMask = c.grow > 0 ? [] : c.align == .left ? [.autoresizingMask, .userResizingMask] : .userResizingMask; return t
    }
    override var isFlipped: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); let n = NotificationCenter.default, names = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification]
        for k in names { n.removeObserver(self, name: k, object: nil) }; if let w = window { for k in names { n.addObserver(self, selector: #selector(focusMoved), name: k, object: w) } }
    }
    @objc private func focusMoved() { table.enumerateAvailableRowViews { v, _ in if v.isSelected { v.needsDisplay = true } } }
    override func layout() {
        super.layout(); let old = scroll.frame.width; scroll.frame = bounds; empty.frame = CGRect(x: 0, y: head.frame.height + 24, width: bounds.width, height: 40)
        if old != bounds.width { fit() }
    }
    /// What the first column keeps for itself before any other may grow.
    var roomy: CGFloat = 460
    private var elastic: NSTableColumn? { table.tableColumns.first { byID[$0.identifier.rawValue]?.align == .left } }
    /// The first column of words takes whatever room the others leave.
    private func fit() {
        guard let first = elastic, bounds.width > 0 else { return }; let room = bounds.width - gutter
        fitting = true; defer { fitting = false }; let had = table.tableColumns.map { $0.isHidden || $0 === first ? 0 : $0.width }
        for t in table.tableColumns where t.isHidden { t.isHidden = false }
        func own(_ t: NSTableColumn) -> CGFloat { if let c = byID[t.identifier.rawValue], c.grow > 0 { return c.width }; return t.width }
        var rest = table.tableColumns.filter { $0 !== first }.reduce(0) { $0 + own($1) }
        for id in droppable where room - rest < first.minWidth { if let t = table.tableColumns.first(where: { $0.identifier.rawValue == id }) { t.isHidden = true; rest -= own(t) } }
        for t in table.tableColumns where !t.isHidden { if let c = byID[t.identifier.rawValue], c.grow > 0 { let w = c.width + clamp((room - rest - roomy) * 0.4, 0, c.grow).rounded(); rest += w - c.width; if t.width != w { t.width = w } } }
        let w = max(first.minWidth, room - rest); if first.width != w { first.width = w }
        if Slate.hurry, let d = drawn, w >= d, w - d < 150, had == table.tableColumns.map({ $0.isHidden || $0 === first ? 0 : $0.width }) { head.needsDisplay = true; return }
        drawn = Slate.hurry ? max(first.minWidth, w - 70) : nil; restyle()
    }
    /// While somebody pulls at the window rows are not drawn again at every step. They are drawn for a first column somewhat narrower than it is, and stretch.
    private var drawn: CGFloat?, fitting = false
    private var less: CGFloat { if Slate.hurry, let d = drawn, let f = elastic { return max(0, f.width - d) }; return 0 }
    override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); drawn = nil; restyle() }
    func restyle() { table.enumerateAvailableRowViews { v, _ in v.needsDisplay = true }; head.needsDisplay = true; empty.needsDisplay = true; table.needsDisplay = true }

    // MARK: Showing rows

    var selection: [Row] { table.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0] : nil } }
    /// True while someone is probably aiming at a row, when reordering would make them miss.
    var isBeingAimedAt: Bool { table.inside && CACurrentMediaTime() - table.lastMove < 1.6 }

    func show(_ new: [Row], glide: Bool = true) {
        let visible = table.rows(in: table.visibleRect), old = rows
        var from: [Int64: Int] = [:]
        if glide && !reduceMotion && !old.isEmpty { for i in max(0, visible.location - 6)..<min(old.count, visible.location + visible.length + 6) { from[identify(old[i])] = i } }
        rows = new; empty.isHidden = !new.isEmpty; if empty.text != emptyText { empty.text = emptyText; empty.needsDisplay = true }
        quiet = true
        if old.count != new.count { NSAnimationContext.runAnimationGroup { $0.duration = 0; $0.allowsImplicitAnimation = false; table.noteNumberOfRowsChanged() } }     // or AppKit animates the table's height
        if !selected.isEmpty {
            var idx = IndexSet(); for (i, r) in new.enumerated() where selected.contains(identify(r)) { idx.insert(i) }
            if idx != table.selectedRowIndexes { table.selectRowIndexes(idx, byExtendingSelection: false) }
        } else if !table.selectedRowIndexes.isEmpty { table.deselectAll(nil) }
        quiet = false
        table.enumerateAvailableRowViews { v, i in
            guard let r = v as? PaintRow else { return }
            r.index = i; r.needsDisplay = true
            if i < new.count, let was = from[identify(new[i])], was != i, let l = r.layer {
                let a = CABasicAnimation(keyPath: "position.y"); a.isAdditive = true; a.fromValue = CGFloat(was - i) * rowHeight; a.toValue = 0; a.duration = 0.28
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); l.add(a, forKey: "glide")
            }
        }
        head.needsDisplay = true
    }
    func select(_ id: Int64?, reveal: Bool = true) {
        selected = id.map { [$0] } ?? []
        guard let id, let i = rows.firstIndex(where: { identify($0) == id }) else { quiet = true; table.deselectAll(nil); quiet = false; return }
        quiet = true; table.selectRowIndexes([i], byExtendingSelection: false); quiet = false
        if reveal { table.scrollRowToVisible(i) }
    }
    /// Sorts plain lists by the chosen column. Nested ones do it themselves with `compare`.
    func sorted(_ list: [Row]) -> [Row] { guard let k = byID[sortID]?.key else { return list }; return DataTable.order(list, k, ascending, identify) }
    static func order<T>(_ list: [T], _ k: (T) -> SortKey, _ ascending: Bool, _ id: (T) -> Int64) -> [T] {
        let keyed = list.map { (k($0), id($0), $0) }
        return keyed.sorted { a, b in a.0 == b.0 ? a.1 < b.1 : (a.0 < b.0) == ascending }.map { $0.2 }
    }
    var sortKey: ((Row) -> SortKey)? { byID[sortID]?.key }
    func sort(by id: String, ascending a: Bool) { sortID = id; ascending = a; head.needsDisplay = true; onSort?() }

    // MARK: Columns

    var visibleColumns: [String] { table.tableColumns.map { $0.identifier.rawValue } }
    func shows(_ id: String) -> Bool { table.tableColumns.contains { $0.identifier.rawValue == id } }
    func toggle(_ id: String) {
        if let t = table.tableColumns.first(where: { $0.identifier.rawValue == id }) { table.removeTableColumn(t) } else if let c = byID[id] {
            table.addTableColumn(make(c))
            // Put it back where the full list has it.
            let order = columns.map(\.id), at = table.tableColumns.dropLast().filter { (order.firstIndex(of: $0.identifier.rawValue) ?? 0) < (order.firstIndex(of: id) ?? 0) }.count
            table.moveColumn(table.numberOfColumns - 1, toColumn: at)
        }
        fit(); onColumns?(visibleColumns); restyle()
    }
    private func columnsMenu() -> NSMenu? {
        guard onColumns != nil else { return nil }
        let m = NSMenu()
        for c in columns where c.align != .left || c.id != columns[0].id { m.addItem(MenuItem(c.title, state: shows(c.id)) { [weak self] in self?.toggle(c.id) }) }
        return m
    }
    @objc private func columnsMoved(_ n: Notification) { onColumns?(visibleColumns); restyle() }
    @objc private func columnsResized(_ n: Notification) { if fitting { return }; if let c = n.userInfo?["NSTableColumn"] as? NSTableColumn, c !== elastic { fit() }; restyle() }

    // MARK: Painting

    private let pad: CGFloat = 10
    private func paintHead(_ c: CGContext) {
        if Wall.ready { Wall.draw(c, behind: head) } else { c.fill(head.bounds, P.ground) }; let h = head.bounds.height
        for (i, t) in table.tableColumns.enumerated() {
            guard let col = byID[t.identifier.rawValue], !t.isHidden else { continue }
            let r = head.headerRect(ofColumn: i), on = col.id == sortID, f = Type.text(11, on ? .semibold : .regular), left = col.align == .left
            let x = left ? r.minX + (i == 0 ? 0 : pad) : r.maxX - pad
            if let total = col.total?(), !total.isEmpty { c.text(total, Type.din(17), P.ink, x: x, y: 18, left ? .left : .right, max: r.width - pad) }
            let w = c.text(col.title, f, on ? P.ink : P.dim, x: x - (on && !left ? 11 : 0), y: h - 11, left ? .left : .right, max: r.width - pad - 4)
            if on {
                let ax = left ? x + w + 5 : r.maxX - pad - 7, ay = h - 15, p = CGMutablePath()
                if ascending { p.move(to: CGPoint(x: ax, y: ay + 2.5)); p.addLine(to: CGPoint(x: ax + 7, y: ay + 2.5)); p.addLine(to: CGPoint(x: ax + 3.5, y: ay - 2)) }
                else { p.move(to: CGPoint(x: ax, y: ay - 2)); p.addLine(to: CGPoint(x: ax + 7, y: ay - 2)); p.addLine(to: CGPoint(x: ax + 3.5, y: ay + 2.5)) }
                p.closeSubpath(); c.addPath(p); c.setFillColor(P.ink); c.fillPath()
            }
        }
        c.hair(x0: 0, x1: head.bounds.width - gutter, y: h - 1, P.rule)
    }
    private func paint(_ v: PaintRow, _ c: CGContext) {
        let bare = Wall.ready; guard v.index >= 0, v.index < rows.count else { if !bare { c.fill(v.bounds, P.ground) }; return }
        let row = rows[v.index], sel = v.isSelected, strong = sel && table.hasKeys
        let back = strong ? P.selection : sel ? P.selectionIdle : v.hovering ? P.plateAlt : P.ground, less = less, flex = elastic.flatMap { table.tableColumns.firstIndex(of: $0) } ?? 0, wide = v.bounds.width - gutter - less; if gutter > 0, !bare { c.fill(CGRect(x: wide, y: 0, width: gutter, height: v.bounds.height), P.ground) }
        if bare && sel { if !Panel.tile(c, CGRect(x: 0, y: 0.5, width: wide, height: v.bounds.height - 1.5), back) { c.fill(CGRect(x: 0, y: 0, width: wide, height: v.bounds.height), back) } }
        else if bare { if v.hovering { c.fill(CGRect(x: 0, y: 0, width: wide, height: v.bounds.height), P.lift) } } else { c.fill(CGRect(x: 0, y: 0, width: wide, height: v.bounds.height), back) }
        if !sel { c.hair(x0: 0, x1: wide, y: v.bounds.height - 1, P.ruleSoft) }
        let faded = isFaded?(row) ?? false
        let ink = strong ? P.selectionInk : faded ? P.ink.mixed(P.dim, 0.6) : P.ink, dim = strong ? P.selectionDim : P.dim, faint = strong ? P.selectionDim : P.faint
        let f = Type.digits(12), tf = Type.text(12)
        for (i, t) in table.tableColumns.enumerated() {
            guard let col = byID[t.identifier.rawValue], !t.isHidden else { continue }
            let q = table.rect(ofColumn: i), r = CGRect(x: q.minX - (i > flex ? less : 0), y: 0, width: q.width - (i == flex ? less : 0), height: v.bounds.height)
            if let q = col.heat?(row), q > 0.1, let res = col.resource, !strong { c.fill(CGRect(x: r.minX + 1, y: 0, width: r.width - 2, height: r.height - 1), P.hue(res).alpha((min(q, 1) - 0.1) / 0.9 * (P.dark ? 0.55 : 0.42))) }
            if let d = col.draw { d(c, r, row, ink, dim, strong); continue }
            let cell = col.cell(row); if cell.text.isEmpty { continue }
            let color = switch cell.tone { case .normal, .strong: ink; case .dim: dim; case .faint: faint; case .alert: strong ? ink : P.critical }
            let left = col.align == .left, face = cell.tone == .strong ? Type.digits(12, .semibold) : left ? tf : f
            c.text(cell.text, face, color, x: left ? r.minX + (i == 0 ? 0 : pad) : r.maxX - pad, y: CGContext.middle(face, r.midY), left ? .left : .right, max: r.width - pad - (left ? 4 : 0))
        }
    }
    private func hover(_ r: Int) {
        if r == hoverRow { return }
        if hoverRow >= 0, hoverRow < table.numberOfRows { (table.rowView(atRow: hoverRow, makeIfNecessary: false) as? PaintRow)?.hovering = false }
        hoverRow = r
        if r >= 0, r < table.numberOfRows { (table.rowView(atRow: r, makeIfNecessary: false) as? PaintRow)?.hovering = true }
    }

    // MARK: NSTableView

    func numberOfRows(in t: NSTableView) -> Int { rows.count }
    func tableView(_ t: NSTableView, rowViewForRow i: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("row")
        let v = t.makeView(withIdentifier: id, owner: nil) as? PaintRow ?? { let v = PaintRow(); v.identifier = id; v.wantsLayer = true; v.layerContentsRedrawPolicy = .onSetNeedsDisplay
            v.painter = { [weak self] r, c in self?.paint(r, c) }
            v.give = { [weak self] in guard let s = self, s.drawn != nil, let f = s.elastic, let i = s.table.tableColumns.firstIndex(of: f) else { return nil }; let l = s.less; return (l, s.table.rect(ofColumn: i).maxX - l - 4) }
            v.spoken = { [weak self] i in guard let s = self, i >= 0, i < s.rows.count else { return "" }; let row = s.rows[i]
                return s.table.tableColumns.compactMap { t in s.byID[t.identifier.rawValue].map { col in let v = col.cell(row).text; return col.align == .left ? v : "\(col.title) \(v)" } }.filter { !$0.isEmpty }.joined(separator: ", ") }
            return v }()
        v.index = i; v.hovering = false; v.needsDisplay = true; return v
    }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? { nil }
    func tableView(_ t: NSTableView, didClick c: NSTableColumn) {
        guard let col = byID[c.identifier.rawValue] else { return }
        if sortID == col.id { ascending.toggle() } else { sortID = col.id; ascending = col.ascendingFirst }
        head.needsDisplay = true; onSort?()
    }
    func tableViewSelectionDidChange(_ n: Notification) {
        if quiet { return }
        selected = Set(selection.map(identify)); onSelect?(selection)
    }
    @objc private func open(_ s: Any?) { let r = table.clickedRow; if r >= 0, r < rows.count { onOpen?(rows[r]) } }
    private func key(_ e: NSEvent) -> Bool {
        guard let ch = e.charactersIgnoringModifiers?.unicodeScalars.first else { return false }
        let plain = e.modifierFlags.intersection([.command, .control, .option]).isEmpty
        switch Int(ch.value) {
        case NSDeleteCharacter, NSBackspaceCharacter: if !selection.isEmpty { onDelete?(selection) }; return true
        case NSRightArrowFunctionKey, NSLeftArrowFunctionKey: if let r = selection.first, let f = onExpand { f(r, Int(ch.value) == NSRightArrowFunctionKey); return true }; return false
        case 13, 3, 32: if let r = selection.first { onOpen?(r); return true }; return false
        case 27: table.deselectAll(nil); return true
        default:
            if plain, let s = e.characters, let u = s.unicodeScalars.first, CharacterSet.alphanumerics.contains(u) || s == ":" || s == "." { onType?(s); return onType != nil }
            return false
        }
    }
}

/// A menu item that carries its own action.
final class MenuItem: NSMenuItem {
    private let act: () -> Void
    init(_ title: String, key: String = "", state: Bool = false, enabled: Bool = true, _ action: @escaping () -> Void) {
        act = action; super.init(title: title, action: #selector(go), keyEquivalent: key); target = self; self.state = state ? .on : .off; isEnabled = enabled
        if !enabled { self.action = nil }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func go() { act() }
}
