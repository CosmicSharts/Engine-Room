//  Charts.swift
//  Everything drawn over time. Charts read the shared histories directly and draw only what is visible.

import AppKit
import EngineC

enum Plot {
    /// The top of a scale and how many equal steps lead up to it.
    typealias Scale = (top: Float, parts: Int)
    /// The lowest top at or above v whose steps are round numbers. `few` asks for a single step in between.
    static func scale(_ v: Float, few: Bool = false) -> Scale {
        guard v > 0, v.isFinite else { return (1, few ? 2 : 4) }
        let unit = pow(10, floor(log10(v)) - 1); var best: Scale = (.infinity, 4)
        for p in few ? [2] : [5, 4, 3] { for k: Float in few ? [5, 7.5, 10, 15, 20, 25, 30, 40, 50] : [2, 2.5, 5, 10, 20, 25, 50] { let t = k * unit * Float(p); if t >= v * 0.9999 && t < best.top * 0.9999 { best = (t, p) } } }
        return best.top.isFinite ? best : (100 * unit, few ? 2 : 4)
    }
    /// The same for sizes counted in 1024s.
    static func binaryScale(_ v: Float, few: Bool = false) -> Scale {
        let g: Float = v >= 1_073_741_824 ? 1_073_741_824 : 1_048_576, s = scale(v / g, few: few)
        return (s.top * g, s.parts)
    }

    /// A small filled line, newest value on the right. Where there was no reading there is no line.
    static func strip(_ c: CGContext, _ r: CGRect, count: Int, step: CGFloat, top: Float, _ line: CGColor, _ area: CGColor, width: CGFloat = 1.25, baseline: Bool = true, rich: Bool = false, _ value: (Int) -> Float) {
        let n = min(count, Int(r.width / step) + 2)
        if baseline { c.fill(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1), area) }
        guard n > 1, top > 0 else { return }
        c.saveGState(); c.clip(to: r.insetBy(dx: 0, dy: -1))
        let p = CGMutablePath(), a = CGMutablePath(); var x = r.maxX, open = false, from: CGFloat = 0
        func close() { if open { a.addLine(to: CGPoint(x: x + step, y: r.maxY)); a.addLine(to: CGPoint(x: from, y: r.maxY)); a.closeSubpath(); open = false } }
        for i in 0..<n {
            let v = value(i)
            if v.isFinite {
                let q = CGPoint(x: x, y: r.maxY - CGFloat(clamp(v / top, 0, 1)) * (r.height - 1.5) - 0.75)
                if open { p.addLine(to: q); a.addLine(to: q) } else { p.move(to: q); a.move(to: q); open = true; from = x }
            } else { close() }
            x -= step
        }
        close()
        c.addPath(a); c.setFillColor(area); c.fillPath()
        if rich { Cut.cast(c, p, line, fine: true) }
        c.addPath(p); c.setStrokeColor(line); c.setLineWidth(width); c.setLineJoin(.round); c.strokePath()
        c.restoreGState()
    }
}

/// What a chart has drawn stays as it is and slides to the left with the time. Only its newest end is drawn again, so a chart costs
/// the same however richly it is drawn. Columns are counted in pixels from a moment that stays put until everything is drawn afresh.
final class Reel {
    private var c: CGContext?, key = "", w = 0, h = 0, left = 0, firm = 0
    var base = 0.0, epoch = 0.0
    /// Everything afresh each time, which has to look just the same.
    var whole = false
    /// The moment columns are counted from: a new one where the clock was put right or the Mac slept.
    func anchor(_ now: Double, _ e: Double) { if key.isEmpty || abs((e - epoch) - (now - base)) > 0.4 || now < base { key = ""; base = now; epoch = e } }
    func drop() { c = nil; key = "" }
    /// `left` is the column at the left edge, `next` the first that later readings can still change.
    func roll(_ k: String, _ r: CGRect, _ s: CGFloat, left l: Int, next: Int, into o: CGContext, _ draw: (CGContext, CGRect) -> Void) {
        if Slate.hurry { drop(); o.saveGState(); o.clip(to: r); o.setLineJoin(.round); draw(o, r); o.restoreGState(); return }                       // another size at every step: nothing worth keeping
        let W = Int((r.width * s).rounded()), H = Int((r.height * s).rounded()); guard W > 0, H > 0 else { return }
        if c == nil || W != w || H != h {
            c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue); w = W; h = H; key = ""
            c?.translateBy(x: 0, y: CGFloat(H)); c?.scaleBy(x: s, y: -s); c?.translateBy(x: -r.minX, y: -r.minY); c?.setLineJoin(.round)
        }
        guard let c, let m = c.data else { return }; let by = l - left, row = c.bytesPerRow; var from = max(firm - l, 0)
        if k != key || by < 0 || by >= W || whole { from = 0 } else if by > 0 { for y in 0..<H { let p = m + y * row; memmove(p, p + by * 4, (W - by) * 4) }; from = min(from, W - by) }
        if from < W { let q = CGRect(x: r.minX + CGFloat(from) / s, y: r.minY, width: CGFloat(W - from) / s, height: r.height); c.saveGState(); c.clip(to: q); c.clear(q); draw(c, q); c.restoreGState() }
        key = k; left = l; firm = next
        guard let p = CGDataProvider(dataInfo: nil, data: m, size: row * H, releaseData: { _, _, _ in }), let i = CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: c.colorSpace!, bitmapInfo: c.bitmapInfo, provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        let was = o.interpolationQuality; o.interpolationQuality = .none; o.image(i, in: r); o.interpolationQuality = was
    }
}

final class TimeChart: Board {
    enum Shape { case lines, stacked, mirrored }
    struct Band { let name: String; let series: Series; let color: () -> CGColor; var scale: Float = 1 }

    var title = "", shape = Shape.lines, bands: [Band] = []
    private var span: Double { Settings.chartSpan }
    /// Fixed top of the scale, or nil to follow the data.
    var top: (() -> Float)?
    var least: Float = 1, binary = false
    var format: (Float) -> String = { Fmt.whole($0) }
    var who: Resource?
    private static let ranges: [(String, Double)] = [("2 min", 120), ("10 min", 600), ("1 hour", 3600)]
    private static var range: Int { ranges.firstIndex { $0.1 == Settings.chartSpan } ?? 0 }
    private var held: Plot.Scale = (0, 4), heldFor = 0.0, highSince = 0.0
    private let hover: Hover = { let h = Hover(); h.isHidden = true; return h }()
    private var spanTabs: Tabs?
    private var plot = CGRect.zero, scale: Float = 1
    private var mouse: CGFloat?
    private var area: NSTrackingArea?

    private struct Slot { var x: CGFloat; var from: Int; var to: Int; var fresh: Bool }
    private var slots: [Slot] = []
    let reel = Reel()
    override func dropPicture() { super.dropPicture(); reel.drop() }
    override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); needsDisplay = true }

    convenience init(_ title: String, _ shape: Shape = .lines, who: Resource? = nil, _ bands: [Band]) {
        self.init(); self.title = title; self.shape = shape; self.bands = bands; self.who = who
        hover.chart = self; addSubview(hover)
        let t = Tabs(TimeChart.ranges.map(\.0), selected: TimeChart.range) { i in Settings.chartSpan = TimeChart.ranges[i].1; AppControl.shared.shell?.redrawTree() }
        spanTabs = t; addSubview(t)
        setAccessibilityElement(true); setAccessibilityRole(.image)
    }
    var hidesRanges = false { didSet { spanTabs?.isHidden = hidesRanges } }
    override func accessibilityLabel() -> String? {
        let s = Store.shared; return title + ": " + bands.map { "\($0.name) \(format(s.history($0.series).count > 0 ? s.at($0.series, 0) * $0.scale : 0))" }.joined(separator: ", ")
    }

    override func layout() {
        super.layout(); hover.frame = bounds
        if let t = spanTabs { t.frame = CGRect(x: bounds.width - t.fitting + 9, y: -3, width: t.fitting, height: 26) }
        layoutPlot()
    }
    private var real: Bool { Panel.ready }
    /// Whole points, so that what slides meets the pixels exactly.
    private func layoutPlot() { let e = real ? ceil(Panel.frame) : 0; plot = CGRect(x: e, y: 36, width: max(1, floor(bounds.width - 58 - e * 2)), height: max(1, floor(bounds.height - 36 - 20 - e))) }

    /// Readings closer together than the eye can tell are taken as one. Which belong together goes by the clock, so nothing drawn earlier changes.
    private func arrange(_ s0: CGFloat) {
        let s = Store.shared; slots.removeAll(keepingCapacity: true)
        guard s.time.count > 0 else { return }
        let now = s.time[0], n = s.time.count, perPoint = Double(plot.width) / span, gap = max(s.host.interval * 3.5, 14), pixel = perPoint * Double(s0), end = ((now - reel.base) * pixel).rounded(), bin = 0.75 / perPoint
        var last = now, was = 0.0
        for i in 0..<n {
            let t = s.time[i]; if t < now - span - gap { break }
            let x = plot.maxX - CGFloat((end - (t - reel.base) * pixel) / Double(s0)), k = (t / bin).rounded(.down); defer { was = k }
            if !slots.isEmpty, k == was, last - t < gap { slots[slots.count - 1].to = i } else { slots.append(Slot(x: x, from: i, to: i, fresh: i == 0 || last - t > gap)) }
            last = t
        }
    }
    /// A mark on the scale needs no more digits than it takes to read it.
    private func mark(_ v: Float) -> String { v <= 0 ? "0" : Fmt.trim(format(v)) }
    private func value(_ b: Band, _ s: Slot) -> Float {
        let h = Store.shared; if s.from == s.to { let v = h.at(b.series, s.from); return v.isFinite && v >= 0 ? v * b.scale : .nan }
        var sum: Float = 0, n: Float = 0
        for i in s.from...s.to { let v = h.at(b.series, i); if v.isFinite && v >= 0 { sum += v; n += 1 } }
        return n > 0 ? sum / n * b.scale : .nan
    }

    override func paint(_ c: CGContext) {
        Stopwatch.cost("chart, wiped") { wipe(c, P.ground) }; if heldFor != span { heldFor = span; held = (0, 4) }; if let t = spanTabs, t.selected != TimeChart.range { t.selected = TimeChart.range }
        let s0 = abs(c.ctm.a); layoutPlot(); if Store.shared.time.count > 0 { reel.anchor(Store.shared.time[0], Store.shared.epoch[0]) }; arrange(s0)
        // Heading and legend
        var x = c.text(title, Type.din(15), P.ink, x: 0, y: 17) + 16
        if bands.count > 1 {
            for b in bands {
                let limit = bounds.width - (hidesRanges ? 0 : spanTabs?.fitting ?? 0) - 8, w = Ink.width(b.name, Type.text(11.5)) + 24
                if x + w > limit { break }
                c.fill(CGRect(x: x, y: 8, width: 9, height: 9), radius: 1.5, b.color()); c.text(b.name, Type.text(11.5), P.dim, x: x + 14, y: 17); x += w
            }
        }
        let values = bands.map { b in slots.map { value(b, $0) } }

        // Scale
        var peak: Float = 0
        if shape == .stacked { for i in slots.indices { var t: Float = 0; for v in values where v[i].isFinite { t += v[i] }; peak = max(peak, t) } }
        else { for v in values { for q in v where q.isFinite { peak = max(peak, q) } } }
        let few = plot.height < 110 || shape == .mirrored; var parts = few ? 2 : 4
        if let t = top { scale = t() } else {
            let v = max(peak * 1.04, least), want = binary ? Plot.binaryScale(v, few: few) : Plot.scale(v, few: few), now = Store.shared.host.time
            // A steady scale is easier to read than a perfect one, so it grows at once and shrinks only after a while.
            if want.top > held.top || want.top < held.top * 0.45 { held = want; highSince = 0 }
            else if want.top < held.top * 0.85 { if highSince == 0 { highSince = now } else if now - highSince > 12 { held = want; highSince = 0 } } else { highSince = 0 }
            scale = held.top; parts = held.parts
        }
        // The window it is seen through, then the grid
        Stopwatch.cost("chart, window") { _ = Panel.draw(c, .window, plot) }; let mid = plot.midY, small = Type.digits(10.5), edge: CGFloat = real ? Panel.frame : 0
        if shape == .mirrored {
            for k in [-2, -1, 0, 1, 2] {
                let y = (mid + CGFloat(k) / 2 * plot.height / 2).rounded(); c.fill(CGRect(x: plot.minX, y: y, width: plot.width, height: 1), k == 0 ? P.rule : P.ruleSoft)
                if k != 0 || plot.height >= 110 { c.text(mark(scale * Float(abs(k)) / 2), small, P.dim, x: plot.maxX + 8 + edge, y: y + 4) }
            }
        } else {
            for k in 0...parts {
                let y = (plot.maxY - CGFloat(k) / CGFloat(parts) * plot.height).rounded(); c.fill(CGRect(x: plot.minX, y: y, width: plot.width, height: 1), k == 0 ? P.rule : P.ruleSoft)
                c.text(mark(scale * Float(k) / Float(parts)), small, P.dim, x: plot.maxX + 8 + edge, y: y + 4)
            }
        }
        let marks: [(Double, String)] = span <= 120 ? [(0, "now"), (60, "1 min ago"), (120, "2 min")] : span <= 600 ? [(0, "now"), (150, "2½ min ago"), (300, "5 min"), (450, "7½ min"), (600, "10 min")] : [(0, "now"), (900, "15 min ago"), (1800, "30 min"), (2700, "45 min"), (3600, "1 hour")]
        for (t, l) in marks {
            let px = plot.maxX - CGFloat(t / span) * plot.width
            c.text(l, Type.text(10.5), P.dim, x: px, y: plot.maxY + 14 + edge, t == 0 ? .right : t == span ? .left : .center)
        }
        // Data
        guard !slots.isEmpty else { hover.refresh(); return }
        c.saveGState(); c.clip(to: plot); let rough = slots.count > 420 || inLiveResize, now = Store.shared.time[0], pixel = Double(plot.width) / span * Double(s0), end = Int(((now - reel.base) * pixel).rounded())
        func y(_ v: Float) -> CGFloat { plot.maxY - CGFloat(clamp(v / scale, 0, 1)) * plot.height }
        func column(_ x: CGFloat) -> Int { end - Int(((plot.maxX - x) * s0).rounded(.up)) }
        let known = values.map { reports($0) ? "1" : "0" }.joined(), reach: CGFloat = 12                         // no glow or shadow goes further than this
        Stopwatch.cost("chart, reel") { reel.roll("\(span) \(scale) \(P.dark) \(rough) \(known) \(real)", plot, s0, left: end - Int((plot.width * s0).rounded()), next: column(slots[min(1, slots.count - 1)].x - reach), into: c) { c, r in
            if real { ruling(c, r, pixel, Double(end), s0) }
            let n = min(slots.count, (slots.firstIndex { $0.x < r.minX - reach } ?? slots.count) + 1)
            switch shape {
            case .lines:
                for (k, b) in bands.enumerated() { Cut.line(c, runs(values[k], n, y), zero: plot.maxY, b.color(), wash: bands.count == 1 || k == 0, rough: rough) }
            case .mirrored:
                let half = plot.height / 2
                for (k, b) in bands.enumerated() { let up: CGFloat = k == 0 ? -1 : 1; Cut.line(c, runs(values[k], n, { mid + up * CGFloat(clamp($0 / self.scale, 0, 1)) * half }), zero: mid, b.color(), wash: true, rough: rough) }
            case .stacked:
                // Layers are only right on top of each other when all of them are known. One this Mac never reports does not count.
                // Each is a sheet that reaches down to the bottom, and the next one up stands behind it.
                let there = values.map(reports); var base = (0..<n).map { i in told(values, there, i) ? Float(0) : .nan }; var tops: [[Float]] = []
                for v in values { base = zip(base, v).map { $0 + ($1.isFinite ? $1 : 0) }; tops.append(base) }
                for (k, b) in bands.enumerated().reversed() { Cut.sheet(c, runs(tops[k], n, y), bottom: plot.maxY, b.color(), rough: rough) }
            }
        } }
        Stopwatch.cost("chart, shade") { Panel.shade(c, plot, falling: shape != .mirrored) }; c.restoreGState()
        hover.refresh()
    }

    private func told(_ values: [[Float]], _ there: [Bool], _ i: Int) -> Bool { var any = false; for (k, v) in values.enumerated() where there[k] { if !v[i].isFinite { return false }; any = true }; return any }
    private func reports(_ v: [Float]) -> Bool { v.contains(where: \.isFinite) }
    /// The unbroken stretches of a line, newest first, among the newest n readings.
    private func runs(_ v: [Float], _ n: Int, _ y: (Float) -> CGFloat) -> [[CGPoint]] {
        var out: [[CGPoint]] = [], at: [CGPoint] = []; at.reserveCapacity(n)
        for (i, s) in slots[0..<n].enumerated() {
            if s.fresh || !v[i].isFinite, !at.isEmpty { out.append(at); at = [] }
            if v[i].isFinite { at.append(CGPoint(x: s.x, y: y(v[i]))) }
        }
        if !at.isEmpty { out.append(at) }; return out
    }
    /// The paper moves with the time: its fine lines stand for set moments and wander to the left.
    private func ruling(_ c: CGContext, _ r: CGRect, _ pixel: Double, _ end: Double, _ s0: CGFloat) {
        let step: Double = span <= 120 ? 10 : span <= 600 ? 60 : 300, now = Store.shared.epoch[0]; var t = (now / step).rounded(.down) * step
        while true { let x = plot.maxX - CGFloat(end - ((t - reel.epoch) * pixel).rounded()) / s0; if x < r.minX - 1 { return }; c.fill(CGRect(x: x, y: plot.minY, width: 1 / s0, height: plot.height), P.ruleSoft); t -= step }
    }

    // MARK: Pointing at a moment

    override func updateTrackingAreas() {
        super.updateTrackingAreas(); if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self); addTrackingArea(a); area = a
    }
    override func mouseMoved(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); point(plot.insetBy(dx: 0, dy: -4).contains(p) ? p.x : nil) }
    override func mouseExited(with e: NSEvent) { point(nil) }
    /// Shows the reading at a horizontal position; also used to draw the state into test pictures.
    func point(_ x: CGFloat?) { mouse = x; hover.refresh() }

    fileprivate func reading() -> (x: CGFloat, rows: [(String, CGColor, String, CGFloat)], title: String, who: [(name: String, bundle: String, glyph: String, value: Float)])? {
        guard let m = mouse, !slots.isEmpty else { return nil }
        guard let s = slots.min(by: { abs($0.x - m) < abs($1.x - m) }), abs(s.x - m) < 30 else { return nil }
        let i = (s.from + s.to) / 2; var base: Float = 0
        let rows = bands.enumerated().map { k, b -> (String, CGColor, String, CGFloat) in
            let v = value(b, s), q = v.isFinite ? v : 0; var yy: CGFloat
            switch shape {
            case .stacked: base += q; yy = plot.maxY - CGFloat(clamp(base / scale, 0, 1)) * plot.height
            case .mirrored: yy = plot.midY + (k == 0 ? -1 : 1) * CGFloat(clamp(q / scale, 0, 1)) * plot.height / 2
            case .lines: yy = plot.maxY - CGFloat(clamp(q / scale, 0, 1)) * plot.height
            }
            return (b.name, b.color(), v.isFinite ? format(v) : "–", yy)
        }
        return (s.x, rows, Fmt.time(Store.shared.epoch[i]), who.map { Store.shared.who($0, i) } ?? [])
    }
    fileprivate var plotRect: CGRect { plot }

    fileprivate final class Hover: Board {
        weak var chart: TimeChart?
        private var shown = false
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        func refresh() { let on = chart?.mouse != nil; if on || shown { shown = on; isHidden = !on; needsDisplay = on } }
        override func paint(_ c: CGContext) {
            guard let ch = chart, let r = ch.reading() else { return }
            let plot = ch.plotRect
            c.fill(CGRect(x: r.x.rounded() - 0.5, y: plot.minY, width: 1, height: plot.height), P.ink.alpha(0.55))
            for q in r.rows { let d = CGRect(x: r.x - 4, y: q.3 - 4, width: 8, height: 8); c.setFillColor(P.ground); c.fillEllipse(in: d.insetBy(dx: -2, dy: -2)); c.setFillColor(q.1); c.fillEllipse(in: d) }
            let f = Type.text(11.5), v = Type.digits(11.5, .medium), lh: CGFloat = 18
            var w: CGFloat = 150
            for q in r.rows { w = max(w, Ink.width(q.0, f) + Ink.width(q.2, v) + 50) }
            let fmt: (Float) -> String = { Entity.format(ch.who ?? .cpu, $0) }
            for q in r.who { w = max(w, min(Ink.width(q.name, f), 150) + Ink.width(fmt(q.value), v) + 58) }
            let h = 26 + CGFloat(r.rows.count) * lh + (r.who.isEmpty ? 0 : 10 + CGFloat(r.who.count) * lh) + 8
            let left = r.x + 14 + w > plot.maxX + 50, box = CGRect(x: left ? max(2, r.x - 14 - w) : r.x + 14, y: clamp(plot.minY + 6, 2, max(2, bounds.height - h - 4)), width: w, height: h)
            c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: 2), blur: 10, color: CGColor(gray: 0, alpha: P.dark ? 0.5 : 0.18)); c.fill(box, radius: 5, P.plate); c.restoreGState()
            if !Panel.draw(c, .key, box) { c.stroke(box.insetBy(dx: 0.5, dy: 0.5), radius: 5, P.rule) }
            c.text(r.title, Type.din(13), P.ink, x: box.minX + 12, y: box.minY + 18)
            var y = box.minY + 26
            for q in r.rows {
                let b = CGContext.middle(f, y + lh / 2); c.fill(CGRect(x: box.minX + 12, y: y + 5, width: 8, height: 8), radius: 1.5, q.1)
                c.text(q.0, f, P.dim, x: box.minX + 27, y: b); c.text(q.2, v, P.ink, x: box.maxX - 12, y: b, .right); y += lh
            }
            if !r.who.isEmpty {
                c.hair(x0: box.minX + 12, x1: box.maxX - 12, y: y + 4, P.rule); y += 10
                for q in r.who {
                    let b = CGContext.middle(f, y + lh / 2); c.icon(bundle: q.bundle, glyph: q.glyph, in: CGRect(x: box.minX + 11, y: y + 2, width: 14, height: 14), ink: P.dim)
                    let vw = c.text(fmt(q.value), v, P.ink, x: box.maxX - 12, y: b, .right); c.text(q.name, f, P.ink, x: box.minX + 31, y: b, max: w - vw - 52); y += lh
                }
            }
        }
    }
}

/// One small chart per core, grouped by kind of core.
final class CoreGrid: Board {
    var perRow = 6
    private let headH: CGFloat = 30
    var cell: CGFloat = 58 { didSet { if cell != oldValue { needsDisplay = true } } }
    func rows(_ w: CGFloat) -> CGFloat { let n = CGFloat(columns(w)); return max(1, Store.shared.clusters.reduce(0) { $0 + ceil(CGFloat($1.cores.count) / n) }) }
    override var bleed: CGFloat { 10 }                                           // for the edges of the slots
    private var gap: CGFloat { Panel.ready ? 12 : 8 }
    func height(_ w: CGFloat) -> CGFloat { let n = CGFloat(columns(w)); return Store.shared.clusters.reduce(0) { $0 + headH + ceil(CGFloat($1.cores.count) / n) * (cell + gap) + 6 } }
    /// As many columns as fit, less one or two where that leaves fewer gaps at the ends of the rows.
    private func columns(_ w: CGFloat) -> Int {
        let fit = max(3, min(perRow, Int((w + 8) / 84))), counts = Store.shared.clusters.map(\.cores.count)
        func gaps(_ k: Int) -> Int { counts.reduce(0) { $0 + (k - $1 % k) % k } }
        return (max(1, fit - 2)...fit).reversed().min { gaps($0) < gaps($1) } ?? fit
    }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground)
        let s = Store.shared; var y: CGFloat = 0
        let hue = P.hue(.cpu), area = Panel.ready ? hue.alpha(P.dark ? 0.24 : 0.17) : P.area(.cpu), gap = gap
        for cl in s.clusters {
            let mhz = cl.cores.compactMap { $0 < s.host.coreMHz.count ? s.host.coreMHz[$0] : nil }, load = cl.cores.reduce(Float(0)) { $0 + ($1 < s.host.cores.count ? s.host.cores[$1] : 0) } / Float(max(cl.cores.count, 1))
            Head.draw(c, "\(cl.name) cores", "\(Fmt.whole(load * 100)) busy, running at \(Fmt.clock(mhz.max() ?? 0))", in: CGRect(x: 0, y: y, width: bounds.width, height: headH)); y += headH
            let cols = columns(bounds.width), w = (bounds.width - gap * CGFloat(cols - 1)) / CGFloat(cols)
            for (i, core) in cl.cores.enumerated() {
                let r = CGRect(x: CGFloat(i % cols) * (w + gap), y: y + CGFloat(i / cols) * (cell + gap) + 2, width: w, height: cell)
                if !Panel.draw(c, .slot, r) { c.fill(r, radius: 3, P.plate) }
                guard core < s.coreLoad.count else { continue }
                let ring = s.coreLoad[core]; c.saveGState(); if Panel.ready { if Slate.hurry { c.clip(to: r) } else { c.addPath(CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil)); c.clip() } }
                Plot.strip(c, CGRect(x: r.minX, y: r.minY + 18, width: r.width, height: r.height - 18), count: ring.count, step: max(1, r.width / 90), top: 1, hue, area, rich: Panel.ready && !Slate.hurry) { ring[$0] }; c.restoreGState()
                c.text(String(core + 1), Type.din(11.5), P.dim, x: r.minX + 7, y: r.minY + 14)
                c.text(Fmt.whole(ring[0] * 100), Type.digits(11, .medium), P.ink, x: r.maxX - 7, y: r.minY + 14, .right)
            }
            y += ceil(CGFloat(cl.cores.count) / CGFloat(cols)) * (cell + gap) + 6
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? { "Load by core: " + Store.shared.host.cores.enumerated().map { "core \($0 + 1) \(Int($1 * 100))%" }.joined(separator: ", ") }
}

/// Apps drawn as areas in proportion to the memory they hold.
final class Treemap: Board {
    var onPick: ((Entity) -> Void)?
    private var cells: [(CGRect, AppGroup?, Float, String)] = [], small: [AppGroup] = []
    private var hoverIndex: Int? { didSet { if oldValue != hoverIndex { needsDisplay = true; toolTip = hoverIndex.map { cells[$0].1.map { "\($0.name): \(Fmt.memory($0.memory)) in \(Fmt.plural($0.procs.count, "process", "processes"))" } ?? cells[$0].3 } } } }
    private var area: NSTrackingArea?

    private func arrange() {
        let all = Store.shared.groups.filter { $0.memory > 0 }.sorted { $0.memory > $1.memory }
        let total = all.reduce(Float(0)) { $0 + Float($1.memory) }; guard total > 0, bounds.width > 40 else { cells = []; return }
        var items: [(AppGroup?, Float, String)] = [], rest: Float = 0, n = 0; small = []
        let least = total * Float(4600 / (bounds.width * max(bounds.height, 1)))                     // smaller than this and there is no room for a name
        for g in all { if items.count < 32 && Float(g.memory) > least { items.append((g, Float(g.memory), g.name)) } else { rest += Float(g.memory); n += 1; if small.count < 24 { small.append(g) } } }
        if rest > 0 { items.append((nil, rest, "\(n) smaller ones: \(Fmt.memory(UInt64(rest)))")) }
        cells = Treemap.squarify(items.map { $0.1 }, bounds).enumerated().map { ($1, items[$0].0, items[$0].1, items[$0].2) }
    }
    /// Bruls, Huizing and van Wijk's layout: rows as close to square as they can be.
    static func squarify(_ v: [Float], _ box: CGRect) -> [CGRect] {
        let total = v.reduce(0, +); guard total > 0 else { return [] }
        let k = box.width * box.height / CGFloat(total), a = v.map { CGFloat($0) * k }
        var out: [CGRect] = [], free = box, i = 0
        func worst(_ s: CGFloat, _ lo: CGFloat, _ hi: CGFloat, _ side: CGFloat) -> CGFloat { max(side * side * hi / (s * s), s * s / (side * side * lo)) }
        while i < a.count {
            let side = min(free.width, free.height); if side <= 0 { out.append(contentsOf: a[i...].map { _ in .zero }); break }
            var j = i, sum: CGFloat = 0, lo = CGFloat.infinity, hi: CGFloat = 0
            while j < a.count {
                let s = sum + a[j], l = min(lo, a[j]), h = max(hi, a[j])
                if j > i && worst(s, l, h, side) > worst(sum, lo, hi, side) { break }
                sum = s; lo = l; hi = h; j += 1
            }
            let thick = sum / side; var at = free.width < free.height ? free.minX : free.minY
            for q in a[i..<j] {
                let len = q / thick
                out.append(free.width < free.height ? CGRect(x: at, y: free.minY, width: len, height: thick) : CGRect(x: free.minX, y: at, width: thick, height: len)); at += len
            }
            if free.width < free.height { free = CGRect(x: free.minX, y: free.minY + thick, width: free.width, height: free.height - thick) } else { free = CGRect(x: free.minX + thick, y: free.minY, width: free.width - thick, height: free.height) }
            i = j
        }
        return out
    }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground); arrange()
        let most = cells.first?.2 ?? 1, hue = P.hue(.memory)
        for (i, q) in cells.enumerated() {
            let r = q.0.insetBy(dx: 1, dy: 1); if r.width < 2 || r.height < 2 { continue }
            let t = ((q.1 == nil ? 0.08 : 0.14 + 0.32 * CGFloat(sqrt(q.2 / most))) * 50).rounded() / 50, color = P.plate.mixed(hue, t + (hoverIndex == i ? 0.12 : 0))
            if !Panel.tile(c, r, color) { c.fill(r, radius: 2, color) }
            guard r.width > 26, r.height > 20 else { continue }
            c.saveGState(); c.clip(to: r); letter(c, r, q.1, q.1?.name ?? "The rest", Fmt.memory(UInt64(q.2))); c.restoreGState()
        }
    }
    /// A name on two lines, broken at a space, after a hyphen or where a capital begins a new word, or nil when it does not fit that way either.
    private static func halves(_ s: String, _ f: Face, _ w: CGFloat) -> [String]? {
        let a = Array(s); var best: (CGFloat, [String])?; if a.count < 4 { return nil }
        for i in 1..<a.count where a[i - 1] == " " || (i > 2 && "-_".contains(a[i - 1])) || (a[i].isUppercase && a[i - 1].isLowercase) {
            let p = String(a[..<i]).trimmingCharacters(in: .whitespaces), q = String(a[i...]), m = max(Ink.width(p, f), Ink.width(q, f)); if m <= w, m < best?.0 ?? .infinity { best = (m, [p, q]) }
        }
        return best?.1
    }
    /// Icon, name and size, arranged to suit the shape of the cell. A name that does not fit is left to the app's icon and the tooltip.
    /// Programs without an icon of their own have nothing else to be known by, so theirs are cut short instead.
    private func letter(_ c: CGContext, _ r: CGRect, _ g: AppGroup?, _ name: String, _ value: String) {
        let big = r.width > 140 && r.height > 84, pad: CGFloat = r.width < 96 ? 6 : 8, x = r.minX + pad, room = r.width - pad * 2 + 2, side: CGFloat = big ? 20 : 15
        let faces = [Type.text(big ? 12.5 : 11.5, big ? .medium : .regular), Type.text(10.5)], beside = g == nil ? room : room - side - 6, valueLine: CGFloat = 17
        var y = r.minY + 6
        if let f = faces.first(where: { Ink.width(name, $0) <= beside }) {                                   // icon and name on one line
            var tx = x; if let g { c.icon(g, in: CGRect(x: x, y: y, width: side, height: side), ink: P.ink); tx += side + 6 }
            let base = CGContext.middle(f, y + side / 2), w = c.text(name, f, P.ink, x: tx, y: base); y += side + 2
            if r.maxY - y < valueLine { let vf = Type.digits(11); if r.maxX - pad - tx - w > Ink.width(value, vf) + 10 { c.text(value, vf, P.ink, x: r.maxX - pad, y: base, .right) }; return }
        } else if let (f, lines) = faces.first(where: { Ink.width(name, $0) <= room }).map({ ($0, [name]) }) ?? faces.lazy.compactMap({ f in Treemap.halves(name, f, room).map { (f, $0) } }).first, r.height >= 8 + CGFloat(lines.count) * 14 {
            if let g, r.height >= 11 + side + CGFloat(lines.count) * 14 + valueLine { c.icon(g, in: CGRect(x: x, y: y, width: side, height: side), ink: P.ink); y += side + 4 }
            for l in lines { c.text(l, f, P.ink, x: x, y: y + 11); y += 14 }; y += 1
        } else if let g {
            c.icon(g, in: CGRect(x: x, y: y, width: side, height: side), ink: P.ink); y += side + 2
            if g.bundle.isEmpty, room > 40, r.maxY - y > 14 + valueLine { c.text(name, Type.text(10.5), P.ink, x: x, y: y + 11, max: room); y += 15 }
        }
        for vf in big ? [Type.din(22), Type.din(15)] : [Type.din(15), Type.digits(11)] where Ink.width(value, vf) <= room && r.maxY - y > vf.cap + 9 { c.text(value, vf, P.ink, x: x, y: y + vf.cap + (big ? 9 : 5)); break }
        guard g == nil, big else { return }; var at = y + Type.din(22).cap + 32                              // what the rest is made of, as far down as there is room
        for q in small { if at > r.maxY - 7 { break }; let w = c.text(Fmt.memory(q.memory), Type.digits(11), P.dim, x: r.maxX - pad, y: at, .right); c.text(q.name, Type.text(11), P.dim, x: x, y: at, max: room - w - 10); at += 16 }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self); addTrackingArea(a); area = a
    }
    override func mouseMoved(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); hoverIndex = cells.firstIndex { $0.0.contains(p) } }
    override func mouseExited(with e: NSEvent) { hoverIndex = nil }
    override func mouseUp(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); if let g = cells.first(where: { $0.0.contains(p) })?.1 { onPick?(g) } }
    override var mouseDownCanMoveWindow: Bool { false }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? { "Memory by app: " + Store.shared.top(.memory, 10).map { "\($0.name) \(Fmt.memory($0.memory))" }.joined(separator: ", ") }
}

/// The five or so biggest users of one resource, each underlined by its share.
final class TopList: Board {
    let resource: Resource
    var rows = 5, title: String
    var onPick: ((Entity) -> Void)?, onTitle: (() -> Void)?
    private var shown: [AppGroup] = []
    private var hoverRow: Int? { didSet { if hoverRow != oldValue { needsDisplay = true } } }
    private var area: NSTrackingArea?
    static let rowHeight: CGFloat = 29
    init(_ r: Resource, rows: Int = 5, title: String? = nil) { resource = r; self.rows = rows; self.title = title ?? r.title; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    var height: CGFloat { Head.height + CGFloat(rows) * TopList.rowHeight }
    /// What a full bar means.
    private func full() -> Float {
        let h = Store.shared.host
        switch resource {
        case .cpu: return Float(Store.shared.coreCount) * 100
        case .memory: return Float(h.memory.total)
        case .gpu: return 100
        case .energy: return max(h.totalWatts.isFinite ? h.totalWatts : 0, 5)
        case .disk: return max(h.diskRead + h.diskWrite, 1_000_000)
        case .network: return max(h.netIn + h.netOut, 100_000)
        }
    }
    override func paint(_ c: CGContext) {
        wipe(c, P.ground)
        Head.draw(c, title, "", in: bounds)
        shown = Store.shared.top(resource, rows).filter { $0.value(resource) > (resource == .disk || resource == .network ? 50 : resource == .memory ? 1 : resource == .energy ? 0.005 : 0.05) }
        let cap = full(), f = Type.text(12.5), v = Type.digits(12, .medium), rh = TopList.rowHeight
        for (i, g) in shown.enumerated() {
            let y = Head.height - 3 + CGFloat(i) * rh, base = CGContext.middle(f, y + rh / 2 - 1)
            if hoverRow == i { c.fill(CGRect(x: -6, y: y + 1, width: bounds.width + 12, height: rh - 1), P.lift) }
            c.icon(g, in: CGRect(x: 0, y: y + 5, width: 17, height: 17), ink: P.dim)
            let val = Entity.format(resource, g.value(resource)), w = c.text(val, v, P.ink, x: bounds.width, y: base, .right)
            c.text(g.name, f, P.ink, x: 24, y: base, max: bounds.width - w - 31)
            Panel.groove(c, x: 0, y: y + rh - 3.5, width: bounds.width, share: CGFloat(clamp(g.value(resource) / cap, 0, 1)), P.hue(resource))
        }
        if shown.isEmpty { c.text(resource == .network && !Store.shared.host.netSure ? "Measuring" : resource == .disk || resource == .network ? "Quiet at the moment" : "Nothing at the moment", Type.text(12), P.faint, x: 0, y: Head.height + 14) }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self); addTrackingArea(a); area = a
    }
    private func row(_ e: NSEvent) -> Int? { let y = convert(e.locationInWindow, from: nil).y - Head.height + 3; let i = Int(floor(y / TopList.rowHeight)); return y >= 0 && i < shown.count ? i : nil }
    override func mouseMoved(with e: NSEvent) { hoverRow = row(e) }
    override func mouseExited(with e: NSEvent) { hoverRow = nil }
    override func mouseUp(with e: NSEvent) { if let i = row(e) { onPick?(shown[i]) } else if convert(e.locationInWindow, from: nil).y < Head.height { onTitle?() } }
    override var mouseDownCanMoveWindow: Bool { false }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { "\(title), biggest users: " + Store.shared.top(resource, rows).map { "\($0.name) \(Entity.format(resource, $0.value(resource)))" }.joined(separator: ", ") }
}
