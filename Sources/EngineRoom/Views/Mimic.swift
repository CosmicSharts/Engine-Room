//  Mimic.swift
//  The Mac drawn as a working plant: cores as filling tanks, memory as one layered tank, pipes that
//  carry what is really moving, fans that turn at their real speed.

import AppKit
import EngineC
import SystemConfiguration

/// Dashes that travel along a pipe. Pure compositing: nothing is redrawn while they move.
final class FlowLayer: CALayer {
    private let row = CAReplicatorLayer(), dash = CALayer()
    private var pace: CGFloat = 0, forward = true
    /// A drop of what the pipe carries, for the photo-real plant.
    var drop: CGImage? { didSet { dash.contents = drop; dash.contentsScale = dropScale; dash.contentsCenter = CGRect(x: 0.45, y: 0, width: 0.1, height: 1); if drop != nil { dash.backgroundColor = nil; cornerRadius = 0 } } }
    var dropScale: CGFloat = 2
    static let step: CGFloat = 15
    override init() { super.init(); masksToBounds = true; cornerRadius = 2; row.addSublayer(dash); addSublayer(row) }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    func place(_ r: CGRect, forward f: Bool) {
        let runs = frame.width > 0 && forward == f; frame = r; forward = f
        row.frame = CGRect(x: -FlowLayer.step, y: 0, width: r.width + FlowLayer.step * 2, height: r.height)
        row.instanceCount = Int(r.width / FlowLayer.step) + 3; row.instanceTransform = CATransform3DMakeTranslation(FlowLayer.step, 0, 0)
        if !runs { start() }
    }
    private func start() {
        row.removeAnimation(forKey: "run"); if pace <= 0 || reduceMotion { return }
        let a = CABasicAnimation(keyPath: "transform.translation.x"); a.fromValue = forward ? 0 : FlowLayer.step; a.toValue = forward ? FlowLayer.step : 0
        a.duration = Double(FlowLayer.step / pace); a.repeatCount = .infinity; a.isRemovedOnCompletion = false
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 20); row.add(a, forKey: "run")
    }
    /// amount: 0 is still, 1 is as much as this pipe ever carries.
    func flow(_ amount: Float, _ color: CGColor) {
        let q = CGFloat(clamp(amount, 0, 1)), h = q <= 0 ? 0 : 2 + q * (bounds.height - 4)
        if let d = drop { dash.isHidden = q <= 0; let w = 6 + q * 6, all = CGFloat(d.width) / dropScale, high = CGFloat(d.height) / dropScale; dash.frame = CGRect(x: 0, y: (bounds.height - high) / 2, width: w + all - 14.6, height: high) }
        else { dash.backgroundColor = color; dash.cornerRadius = min(h / 2, 1.5); dash.frame = CGRect(x: 2, y: (bounds.height - h) / 2, width: 8, height: h) }
        let p: CGFloat = q <= 0 ? 0 : (10 + q * 60).rounded(.up) / 1, coarse = (p / 6).rounded() * 6
        if coarse != pace { pace = coarse; start() }                              // only restart for a change you could see
    }
    func rest(_ still: Bool) { if still { row.removeAnimation(forKey: "run") } else if row.animation(forKey: "run") == nil { start() } }
}

final class Mimic: Board {
    private let dial = TelegraphView()
    private var tanks: [CALayer] = [], cells: [CALayer] = [], strata: [CALayer] = [], drive = CALayer(), fans: [CALayer] = [], cellBar = CALayer()
    private let flows = (0..<6).map { _ in FlowLayer() }
    private var fanPace: [Float] = []
    // The photo-real plant: a still picture of all that stays put, and above it the parts that move.
    private struct Glass { var k: CGFloat, body: CGRect, well: CGRect }
    private let base = CALayer()                                                  // the still picture, beneath the lettering
    private var stand: [CALayer] = []                                             // its parts one by one, while somebody pulls at the window
    override var under: CALayer? { real ? base : nil }
    private var real = false, still = false, glasses: [Glass] = [], wells: [CALayer] = [], lampRects: [CGRect] = [], pipeGlass: [CALayer] = [], driveWell = CALayer(), jar = Jar(), pale = [false, false, false, false], jarAt = CGRect.zero
    private var grain: CGFloat { window?.backingScaleFactor ?? 2 }
    private func onPixels(_ r: CGRect) -> CGRect { let s = grain; func q(_ v: CGFloat) -> CGFloat { (v * s).rounded() / s }; return CGRect(x: q(r.minX), y: q(r.minY), width: q(r.width), height: q(r.height)) }
    /// Room at the right-hand edge for shadows.
    static let verge: CGFloat = 14
    /// The least it needs. Anything more goes to the dial, the tanks and a few extra figures.
    static let height: CGFloat = 350

    // Geometry, worked out once per size.
    private var chip = CGRect.zero, cpuBox = CGRect.zero, gpuBox = CGRect.zero, tank = CGRect.zero, disk = CGRect.zero, net = CGRect.zero
    private var tankRects: [CGRect] = [], tankCore: [Int] = [], clusterX: [(CGFloat, CGFloat)] = [], cellRects: [CGRect] = [], pipes: [CGRect] = [], fanRects: [CGRect] = [], battery = CGRect.zero
    private var laid = CGSize.zero, strip: CGFloat = 0, tight = false, lift: CGFloat = 0
    var onPick: ((PageID) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame); layer?.insertSublayer(base, at: 0); addSubview(dial)
        driveWell.masksToBounds = true; layer?.addSublayer(driveWell); layer?.addSublayer(drive)
        layer?.addSublayer(jar.layer); for _ in 0..<4 { let l = CALayer(); strata.append(l); layer?.addSublayer(l) }
        flows.forEach { layer?.addSublayer($0) }; for _ in flows { let l = CALayer(); pipeGlass.append(l); layer?.addSublayer(l) }
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("The state of this Mac")
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    private func plan() {
        let s = Store.shared, W = bounds.width - Mimic.verge; guard W > 400, laid != bounds.size || tankRects.count != s.coreCount || fans.count != s.host.fans.count || cells.count != Int(s.host.gpu.cores) else { return }
        real = Plant.ready; laid = bounds.size; lift = max(0, bounds.height - Mimic.height)
        tight = W < 880
        let up = clamp(min(lift * 0.45, (W - 1000) * 0.3), 0, 130), dialSide = (tight ? 190 : 212) + up, x0 = (tight ? 212 : 244) + up, pipe: CGFloat = tight ? 52 : 62, memW: CGFloat = tight ? 138 : clamp(W * 0.15, 132, 168), ioW: CGFloat = tight ? 126 : clamp(W * 0.155, 140, 190)
        dial.frame = CGRect(x: -6, y: ((lift - up) * 0.4).rounded(), width: dialSide, height: dialSide)
        let chipW = W - x0 - pipe * 2 - memW - ioW
        chip = CGRect(x: x0, y: 2, width: chipW, height: 288 + lift)
        tank = CGRect(x: chip.maxX + pipe, y: 26, width: memW, height: 264 + lift)
        let box = 134 + (lift / 2).rounded(), cores = 112 + (lift * 0.72).rounded()
        disk = CGRect(x: W - ioW, y: 2, width: ioW, height: box); net = CGRect(x: W - ioW, y: chip.maxY - box, width: ioW, height: box)

        // Cores
        cpuBox = CGRect(x: chip.minX + 16, y: chip.minY + 40, width: chip.width - 32, height: cores)
        let cl = s.clusters, n = cl.reduce(0) { $0 + $1.cores.count }, big: CGFloat = 16, gap: CGFloat = chipW > 300 ? 4 : 2.5
        let w = (cpuBox.width - big * CGFloat(cl.count - 1) - gap * CGFloat(n - cl.count)) / CGFloat(max(n, 1)); func snap(_ v: CGFloat) -> CGFloat { (v * 2).rounded() / 2 }      // the odd half point is shared out, so the last core ends at the edge
        tankRects = []; tankCore = []; clusterX = []; var x = cpuBox.minX
        for c in cl { let from = x; for core in c.cores { tankRects.append(CGRect(x: snap(x), y: cpuBox.minY, width: snap(x + w) - snap(x), height: cpuBox.height)); tankCore.append(core); x += w + gap }; clusterX.append((snap(from), snap(x - gap))); x += big - gap }
        // Graphics
        let gn = max(Int(s.host.gpu.cores), 1), per = gn > 10 ? Int(ceil(Double(gn) / 2)) : gn, rows = gn > 10 ? 2 : 1
        gpuBox = CGRect(x: cpuBox.minX, y: cpuBox.maxY + 62, width: cpuBox.width, height: 162 + lift - cores)
        let cg: CGFloat = 4, cw = (gpuBox.width - cg * CGFloat(per - 1)) / CGFloat(per), ch = (gpuBox.height - cg * CGFloat(rows - 1)) / CGFloat(rows)
        cellRects = (0..<gn).map { CGRect(x: gpuBox.minX + CGFloat($0 % per) * (cw + cg), y: gpuBox.minY + CGFloat($0 / per) * (ch + cg), width: cw, height: ch) }

        // Pipes: chip and memory, then memory with storage, then memory with the network. Two lanes each.
        func lanes(_ a: CGFloat, _ b: CGFloat, _ y: CGFloat) -> [CGRect] { [CGRect(x: a, y: y - 15, width: b - a, height: 12), CGRect(x: a, y: y + 3, width: b - a, height: 12)] }
        pipes = lanes(chip.maxX, tank.minX, chip.midY + 10) + lanes(tank.maxX, disk.minX, disk.midY + 8) + lanes(tank.maxX, net.minX, net.midY + 4)
        strip = 306 + lift

        CATransaction.begin(); CATransaction.setDisableActions(true)
        let same = tanks.count == tankRects.count && cells.count == cellRects.count && fans.count == s.host.fans.count && wells.count == (real ? tanks.count : 0), k0 = glasses.first?.k ?? 0
        if !same { (tanks + cells + fans + wells).forEach { $0.removeFromSuperlayer() } }
        if real {
            let pitch = w + gap, k = min((pitch - 1.5) / 14.9, 1.4)
            // Each level keeps off the next tube; the last of a row may throw its coloured shadow as far as it goes
            glasses = tankRects.enumerated().map { i, r in let last = i + 1 == tankRects.count || tankRects[i + 1].minX - r.minX > pitch * 1.2; return Glass(k: k, body: CGRect(x: r.midX - 7.45 * k, y: r.minY, width: 14.9 * k, height: r.height), well: onPixels(CGRect(x: r.midX - 6.6 * k, y: r.minY + 14 * k, width: pitch + (last ? 10 * k : 0), height: r.height - 28 * k))) }
            if !same { wells = glasses.map { _ in let l = CALayer(); l.masksToBounds = true; layer?.addSublayer(l); return l }; tanks = wells.map { let l = CALayer(); $0.addSublayer(l); return l } }; for (g, l) in zip(glasses, wells) { l.frame = g.well }
            lampRects = cellRects.map { let d = min(min($0.width, $0.height) - 0.5, 30); return CGRect(x: $0.midX - d / 2, y: $0.midY - d / 2, width: d, height: d) }
        } else if !same { wells = []; tanks = tankRects.map { _ in let l = CALayer(); layer?.addSublayer(l); return l } }
        if !same { cells = cellRects.map { _ in let l = CALayer(); layer?.addSublayer(l); return l }; fans = s.host.fans.map { _ in let l = CALayer(); layer?.addSublayer(l); return l }; fanPace = fans.map { _ in 0 } }
        for (r, l) in zip(cellRects, cells) { l.frame = r; l.cornerRadius = real ? 0 : 2 }
        fanRects = fans.indices.map { CGRect(x: x0 + CGFloat($0) * 30, y: strip + 2, width: 26, height: 26) }; for (r, l) in zip(fanRects, fans) { l.bounds = CGRect(x: 0, y: 0, width: 26, height: 26); l.position = CGPoint(x: r.midX, y: r.midY) }
        for (i, f) in flows.enumerated() { f.place(real ? pipes[i].insetBy(dx: 10, dy: -4) : pipes[i].insetBy(dx: 0, dy: 1), forward: [false, true, false, true, false, true][i]) }
        if Slate.hurry, same, real, k0 > 0, dressedFor === P { follow(); CATransaction.commit(); return }
        CATransaction.commit(); dress()
    }
    override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); Plant.forget(); laid = .zero; needsLayout = true }
    private func put(_ l: CALayer, _ p: Plant.Part, _ r: CGRect, _ k: CGFloat = 1) { l.frame = onPixels(Plant.around(p, r, k)) }
    /// While somebody pulls at the window nothing is pictured again. Every part stretches where it can and moves to its new place.
    private func follow() {
        let s = grain; for (r, l) in zip(lampRects, cells) { put(l, .lampOn, r, r.width / 21.6) }; jarAt = onPixels(Plant.around(.jar, tank)); jar.layer.frame = onPixels(tank); placeDrive(); for i in pipeGlass.indices { put(pipeGlass[i], .pipe, pipeBody(i)) }
        for (r, l) in zip(fanRects, fans) { let k = r.width / 40.8; l.bounds = CGRect(x: 0, y: 0, width: 36 * k, height: 36 * k); l.position = CGPoint(x: r.midX, y: r.midY) }
        var parts: [(Plant.Part, CGRect, CGFloat)] = [chip, disk, net].map { (.plate, $0, 1) }; parts += [(.apps, tank, 1), (.jar, tank, 1), (.sight, sightBody, 1)]
        parts += glasses.map { (.tube, $0.body, $0.k) }; parts += lampRects.map { (.lampOff, $0, $0.width / 21.6) }; parts += fanRects.map { (.fan, $0, $0.width / 40.8) }
        if stand.count != parts.count {
            stand.forEach { $0.removeFromSuperlayer() }; stand = parts.map { _ in let l = CALayer(); base.addSublayer(l); return l }; base.contents = nil; still = false
            var seen: [Plant.Part: Any] = [:]; for (l, q) in zip(stand, parts) { if seen[q.0] == nil { seen[q.0] = Plant.whole(q.0, q.2, scale: s).flatMap { Slate.memory($0) } }; l.contents = seen[q.0]; l.contentsScale = s; l.contentsCenter = Plant.middle(q.0, flipped: l.contentsAreFlipped()) }
            stand[3].opacity = 0.55; stand[3].mask = CAShapeLayer()                // light that came through the liquid falls on the wall, but not inside the jar
        }
        base.frame = bounds; for (l, q) in zip(stand, parts) { put(l, q.0, q.1, q.2) }
        if let m = stand[3].mask as? CAShapeLayer { let o = stand[3].frame.origin, p = CGMutablePath(); m.frame = stand[3].bounds; p.addRect(m.bounds); p.addPath(Mimic.jarShape(tank), transform: CGAffineTransform(translationX: -o.x, y: -o.y)); m.path = p; m.fillRule = .evenOdd }
    }
    private func pipeBody(_ i: Int) -> CGRect { CGRect(x: pipes[i].minX, y: pipes[i].midY - 8.2, width: pipes[i].width, height: 16.4) }
    private func placeDrive() { let sight = sightBody; driveWell.frame = onPixels(CGRect(x: sight.minX + 6.6, y: sight.midY - 18, width: sight.width - 13.2, height: 36)) }
    /// Gives every moving part its picture, at the size it has now.
    private func dressReal() {
        Plant.wanted(); let s = grain; still = false
        if let g = glasses.first { let i = Plant.image(.level, CGSize(width: 44 * g.k, height: g.well.height + 7 * g.k + 3), g.k, scale: s); for l in tanks { l.contents = i; l.contentsScale = s } }
        if let r = lampRects.first { let k = r.width / 21.6, i = Plant.image(.lampOn, Plant.around(.lampOn, r, k).size, k, scale: s); for (r, l) in zip(lampRects, cells) { l.backgroundColor = nil; l.contents = i; l.contentsScale = s; l.frame = onPixels(Plant.around(.lampOn, r, k)) } }
        jarAt = onPixels(Plant.around(.jar, tank)); strata.forEach { $0.backgroundColor = nil }; let t = onPixels(tank); jar.layer.frame = t
        jar.dress(t.size, picture: jarAt.offsetBy(dx: -t.minX, dy: -t.minY), roof: bore.minY - t.minY, outline: Mimic.jarShape(CGRect(origin: .zero, size: t.size)), scale: s)
        placeDrive(); if drive.superlayer !== driveWell { drive.removeFromSuperlayer(); driveWell.addSublayer(drive) }
        drive.backgroundColor = nil; drive.contents = Plant.image(.sightLevel, CGSize(width: driveWell.frame.width + 22, height: 36), scale: s); drive.contentsScale = s
        for (i, f) in flows.enumerated() {
            f.dropScale = s; f.drop = Plant.image([.slugMemory, .slugDisk, .slugNetwork][i / 2], CGSize(width: 26, height: 20), scale: s)
            let r = onPixels(Plant.around(.pipe, pipeBody(i))), l = pipeGlass[i]; l.frame = r; l.contentsScale = s; l.contents = Plant.image(.pipe, r.size, scale: s)
        }
        for (r, l) in zip(fanRects, fans) { let k = r.width / 40.8; l.contents = Plant.image(.rotor, CGSize(width: 36 * k, height: 36 * k), k, scale: s); l.contentsScale = s; l.bounds = CGRect(x: 0, y: 0, width: 36 * k, height: 36 * k); l.position = CGPoint(x: r.midX, y: r.midY) }
    }
    private var sightBody: CGRect { let b = driveBar; return CGRect(x: b.minX - 2, y: b.midY - 8.4, width: b.width + 4, height: 16.8) }
    /// Everything that stays put, in one picture.
    private func stillPicture() {
        let s = grain; stand.forEach { $0.removeFromSuperlayer() }; stand = []; base.frame = bounds; base.contentsScale = s; still = true
        base.contents = Slate.picture(Int((bounds.width * s).rounded()), Int((bounds.height * s).rounded())) { background($0, s) }; Plant.close()
    }
    private func background(_ c: CGContext, _ s: CGFloat) {
        c.translateBy(x: 0, y: CGFloat(c.height)); c.scaleBy(x: s, y: -s); if !Wall.ready { c.fill(CGRect(origin: .zero, size: CGSize(width: bounds.width + 1, height: bounds.height + 1)), P.ground) }; let was = c.interpolationQuality; c.interpolationQuality = .none; defer { c.interpolationQuality = was }
        for r in [chip, disk, net] { Plant.draw(c, .plate, r, scale: s) }
        c.saveGState(); c.addRect(CGRect(origin: .zero, size: bounds.size)); c.addPath(Mimic.jarShape(tank)); c.clip(using: .evenOdd); c.setAlpha(0.55); Plant.draw(c, .apps, tank, scale: s); c.restoreGState()      // light that came through the liquid falls on the wall
        Plant.draw(c, .jar, tank, scale: s); Plant.draw(c, .sight, sightBody, scale: s)
        for g in glasses { Plant.draw(c, .tube, g.body, g.k, scale: s) }; for r in lampRects { Plant.draw(c, .lampOff, r, r.width / 21.6, scale: s) }; for r in fanRects { Plant.draw(c, .fan, r, r.width / 40.8, scale: s) }
    }
    override func layout() { super.layout(); plan(); update(animated: false) }

    override func restyle() { Plant.forget(); if laid.width > 0, real != Plant.ready { laid = .zero; needsLayout = true } else { dress() } }
    /// The look its parts were last dressed for. A page that is not on screen does not hear of a change from day to night.
    private weak var dressedFor: Palette?
    override func dropPicture() {
        super.dropPicture(); still = false; stand.forEach { $0.removeFromSuperlayer() }; stand = []; CATransaction.begin(); CATransaction.setDisableActions(true); base.contents = nil; CATransaction.commit(); guard real, dressedFor != nil else { return }; dressedFor = nil; CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        (tanks + cells + fans + pipeGlass + [drive]).forEach { $0.contents = nil }; jar.drop(); flows.forEach { $0.drop = nil }; Plant.rest()
    }
    private func dress() {
        dressedFor = P; CATransaction.begin(); CATransaction.setDisableActions(true); if real { dressReal(); CATransaction.commit(); return }
        let cpu = P.hue(.cpu), gpu = P.hue(.gpu)
        tanks.forEach { $0.backgroundColor = cpu }; cells.forEach { $0.backgroundColor = gpu }; drive.backgroundColor = P.hue(.disk)
        for (i, l) in strata.enumerated() { l.backgroundColor = P.memory[i] }
        for l in fans { l.contentsScale = 2; l.contents = Mimic.wheel(26, P.dim) }
        CATransaction.commit()
    }
    private static func wheel(_ side: CGFloat, _ color: CGColor) -> CGImage? {
        let s: CGFloat = 3; guard let c = CGContext(data: nil, width: Int(side * s), height: Int(side * s), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: s, y: s); let o = side / 2, R = side / 2 - 1
        c.setFillColor(color); c.setStrokeColor(color); c.translateBy(x: o, y: o)
        for _ in 0..<7 { // swept blades
            let p = CGMutablePath(); p.move(to: CGPoint(x: 0, y: R * 0.2)); p.addQuadCurve(to: CGPoint(x: R * 0.62, y: R * 0.72), control: CGPoint(x: R * 0.05, y: R * 0.75))
            p.addQuadCurve(to: CGPoint(x: R * 0.2, y: 0), control: CGPoint(x: R * 0.5, y: R * 0.28)); p.closeSubpath(); c.addPath(p); c.fillPath(); c.rotate(by: .pi * 2 / 7)
        }
        c.fillEllipse(in: CGRect(x: -R * 0.24, y: -R * 0.24, width: R * 0.48, height: R * 0.48)); c.setLineWidth(1.1); c.strokeEllipse(in: CGRect(x: -R, y: -R, width: R * 2, height: R * 2)); return c.makeImage()
    }

    // MARK: Live values

    /// How much of a pipe a rate fills, on a scale where each doubling looks the same.
    private static func amount(_ v: Float, from lo: Float, to hi: Float) -> Float { v < lo ? 0 : clamp(0.08 + 0.92 * log(v / lo) / log(hi / lo), 0, 1) }

    func update(animated: Bool = true) {
        if laid.width > 0, dressedFor !== P { if dressedFor == nil && real == Plant.ready { dress() } else { restyle() }; needsDisplay = true }; plan(); let s = Store.shared, h = s.host; guard laid.width > 0, !tankRects.isEmpty else { return }
        CATransaction.begin()
        if animated && !reduceMotion { CATransaction.setAnimationDuration(0.45); CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut)) } else { CATransaction.setDisableActions(true) }
        for (i, l) in tanks.enumerated() {
            let r = tankRects[i], v = tankCore[i] < h.cores.count ? CGFloat(h.cores[tankCore[i]]) : 0, q = max(1.5, (r.height - 2) * v)
            if real { let g = glasses[i], H = g.well.height; l.frame = CGRect(x: -15.4 * g.k, y: H - max(1.5, H * v) - 7 * g.k, width: 44 * g.k, height: H + 7 * g.k + 3); continue }
            l.frame = CGRect(x: r.minX + 1, y: r.maxY - 1 - q, width: r.width - 2, height: q)
        }
        let lit = h.gpu.utilization / 100 * Float(cells.count)
        for (i, l) in cells.enumerated() { let v = clamp(lit - Float(i), 0, 1); l.opacity = real ? pow(v, 0.7) : v * 0.92 }
        let m = h.memory, total = CGFloat(max(m.total, 1)), room = bore, held = [m.wired, m.app, m.compressed, m.cached].map { CGFloat($0) / total }
        // The liquids flow to a new height, but a Mac with every core at work is not asked for more
        if real { var y = room.maxY - tank.minY; jar.set(held.map { y -= $0 * room.height; return y }, from: animated && !reduceMotion && h.cpu < 85 ? self : nil) } else {
            var y = tank.maxY - 2; for (i, v) in held.enumerated() { let q = v * (tank.height - 4); strata[i].frame = CGRect(x: tank.minX + 2, y: y - q + 1, width: tank.width - 4, height: max(0, q - 1)); y -= q }
        }
        if let v = h.volumes.first(where: { $0.mount == "/" }), v.total > 0 {
            let bar = driveBar, used = CGFloat(v.total - v.free) / CGFloat(v.total); if real { let w = driveWell.bounds.width; drive.frame = CGRect(x: w * used - w - 2, y: 0, width: w + 22, height: 36) } else { drive.frame = CGRect(x: bar.minX + 1, y: bar.minY + 1, width: (bar.width - 2) * used, height: bar.height - 2) }
        }
        CATransaction.commit()

        CATransaction.begin(); CATransaction.setDisableActions(true)
        let mem = P.hue(.memory), dk = P.hue(.disk), nt = P.hue(.network), A = Mimic.amount
        flows[0].flow(A(h.memRead, 0.4, 250), mem); flows[1].flow(A(h.memWrite, 0.4, 250), mem)
        flows[2].flow(A(h.diskRead, 40_000, 6e9), dk); flows[3].flow(A(h.diskWrite, 40_000, 6e9), dk)
        flows[4].flow(A(h.netIn, 3_000, 2e8), nt); flows[5].flow(A(h.netOut, 3_000, 2e8), nt)
        for (i, f) in h.fans.enumerated() where i < fans.count { spin(i, f.rpm) }
        CATransaction.commit()
        dial.set(cpu: h.cpu, gpu: h.gpuPresent ? h.gpu.utilization : 0, memory: Float(m.total > 0 ? 100 * Double(m.total - m.free - m.cached) / Double(m.total) : 0))
        needsDisplay = true
    }
    /// Shown slower than life, but in proportion: 6,000 rpm is one and a half turns a second.
    private func spin(_ i: Int, _ rpm: Float) {
        let pace = (rpm / 400).rounded(); if pace == fanPace[i] { return }; fanPace[i] = pace
        let l = fans[i], now = (l.presentation() ?? l).value(forKeyPath: "transform.rotation.z") as? CGFloat ?? 0; l.removeAnimation(forKey: "spin")
        guard pace > 0, !reduceMotion else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z"); a.fromValue = now; a.toValue = now + .pi * 2; a.duration = Double(10 / pace); a.repeatCount = .infinity; a.isRemovedOnCompletion = false
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 20); l.add(a, forKey: "spin")
    }
    /// The inside of the jar.
    /// The jar's outline: square at the neck, rounded at the foot.
    private static func jarShape(_ r: CGRect) -> CGPath {
        let p = CGMutablePath(), k: CGFloat = 12; p.move(to: r.origin); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: k)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: r.origin, radius: k); p.closeSubpath(); return p
    }
    private var bore: CGRect { real ? CGRect(x: tank.minX + 6.5, y: tank.minY + 7, width: tank.width - 13, height: tank.height - 13.5) : tank.insetBy(dx: 2, dy: 2) }
    private var driveBar: CGRect { CGRect(x: disk.minX + 14, y: disk.minY + 40, width: disk.width - 28, height: 14) }

    // MARK: Painting

    private func casing(_ c: CGContext, _ r: CGRect) { c.fill(r, radius: 6, P.plate); c.stroke(r.insetBy(dx: 0.5, dy: 0.5), radius: 6, P.rule) }

    override func paint(_ c: CGContext) {
        if real { if laid.width > 0, !still, stand.isEmpty { stillPicture() } } else { wipe(c, P.ground) }; guard laid.width > 0 else { return }
        let s = Store.shared, h = s.host, small = Type.text(11.5), num = Type.digits(11.5, .medium), head = Type.din(14)

        // The order
        let load = max(h.cpu, h.gpuPresent ? h.gpu.utilization : 0), n = Telegraph.order(load)
        c.text(Telegraph.orders[n], Type.din(25), P.ink, x: dial.frame.midX, y: dial.frame.maxY + 26, .center)
        c.paragraph(Mimic.sentence(), Type.text(12.5), P.dim, in: CGRect(x: 0, y: dial.frame.maxY + 37, width: dial.frame.midX * 2, height: 60), lines: 3, align: .center)
        // Key to the marks round the rim, set like the readings beside it
        let used = h.memory.total > 0 ? Float(100 * Double(h.memory.total - h.memory.free - h.memory.cached) / Double(h.memory.total)) : 0, kf = Type.text(11), kn = Type.din(14), most = Ink.width("100%", kn), between: CGFloat = 20
        let key = [(Resource.cpu, h.cpu), (.gpu, h.gpu.utilization), (.memory, used)].map { ($0.0, Fmt.whole($0.1), 14 + max(most, Ink.width($0.0.title, kf))) }
        var kx = max(0, dial.frame.midX - (key.reduce(0) { $0 + $1.2 } + between * 2) / 2)
        for (r, v, w) in key {
            let ty = strip + 13, p = CGMutablePath(); p.move(to: CGPoint(x: kx, y: ty - 9)); p.addLine(to: CGPoint(x: kx + 10, y: ty - 9)); p.addLine(to: CGPoint(x: kx + 5, y: ty - 1)); p.closeSubpath(); c.addPath(p); c.setFillColor(P.hue(r)); c.fillPath()
            c.text(v, kn, P.ink, x: kx + 14, y: ty); c.text(r.title, kf, P.dim, x: kx + 14, y: ty + 14); kx += w + between
        }

        // Chip
        if !real { casing(c, chip) }
        let heat = [h.heat.cpu.isFinite ? Fmt.celsius(h.heat.cpu) : "", h.cpuWatts >= 0 ? Fmt.watts(h.cpuWatts + max(h.gpuWatts, 0)) : ""].filter { !$0.isEmpty }.joined(separator: ", ")
        let hw = c.text(heat, num, P.ink, x: chip.maxX - 16, y: chip.minY + 24, .right)
        let room = chip.width - hw - 40; c.text(Ink.width(s.chip, head) <= room ? s.chip : s.chip.replacingOccurrences(of: "Apple ", with: ""), head, P.ink, x: chip.minX + 16, y: chip.minY + 24, max: room)
        if !real { for r in tankRects { c.fill(r, radius: 2, P.well) } }
        for (i, cl) in s.clusters.enumerated() {
            let (a, b) = clusterX[i], mhz = cl.cores.compactMap { $0 < h.coreMHz.count ? h.coreMHz[$0] : nil }.max() ?? 0, y = cpuBox.maxY + 15, t = mhz > 0 ? Fmt.clock(mhz) : "", nf = Type.text(11.5, .medium)
            // The clock goes beside the name where both fit, and under it where they do not.
            c.text(cl.name, nf, P.ink, x: a, y: y, max: b - a + 4); let level = clusterX.enumerated().allSatisfy { Ink.width(s.clusters[$0].name, nf) + Ink.width("0.00 GHz", Type.digits(11.5)) + 8 < $1.1 - $1.0 }
            if level { c.text(t, Type.digits(11.5), P.dim, x: b, y: y, .right) } else { c.text(t, Type.digits(11), P.dim, x: a, y: y + 14) }
        }
        let gy = gpuBox.minY - 10; let gw = c.text("Graphics", Type.text(11.5, .medium), P.ink, x: gpuBox.minX, y: gy)
        c.text(Fmt.whole(h.gpu.utilization), num, P.ink, x: gpuBox.minX + gw + 8, y: gy)
        if h.gpuMHz > 0 && h.gpu.utilization > 0 { c.text(Fmt.clock(h.gpuMHz), Type.digits(11.5), P.dim, x: gpuBox.maxX, y: gy, .right) }
        if !real { for r in cellRects { c.fill(r, radius: 2, P.well) } }

        // Memory
        let m = h.memory
        c.text("Memory", head, P.ink, x: tank.minX, y: 17); c.text("\(Fmt.fix(Double(m.total) / 1_073_741_824, 0)) GB", num, P.dim, x: tank.maxX, y: 17, .right)
        if !real { c.fill(tank, radius: 5, P.well); c.stroke(tank.insetBy(dx: 0.5, dy: 0.5), radius: 5, P.rule) }
        let total = CGFloat(max(m.total, 1)); if m.free > 0, CGFloat(m.free) / total * tank.height > (real ? 30 : 20) { let y = tank.minY + (real ? 25 : 17); c.text("Free", small, P.dim, x: tank.minX + (real ? 15 : 12), y: y); c.text(Fmt.memory(m.free), num, P.ink, x: tank.maxX - (real ? 15 : 12), y: y, .right) }

        // Storage and network
        if !real { casing(c, disk); casing(c, net) }
        c.text("Storage", head, P.ink, x: disk.minX + 14, y: disk.minY + 24)
        if !real { c.fill(driveBar, radius: 2, P.well) }
        if let v = h.volumes.first(where: { $0.mount == "/" }) {
            c.text(Fmt.storage(v.free) + " free", small, P.dim, x: disk.minX + 14, y: driveBar.maxY + 18, max: disk.width - 28)
            c.text("of " + Fmt.storage(v.total), small, P.dim, x: disk.minX + 14, y: driveBar.maxY + 35, max: disk.width - 28)
        }
        if m.swap_used > 0 { c.text("Swap " + Fmt.memory(m.swap_used), small, m.swap_used > m.total / 3 ? P.critical : P.dim, x: disk.minX + 14, y: driveBar.maxY + 57, max: disk.width - 28) }
        // A taller box has room for the other volumes, and for what has gone over the network so far.
        func pair(_ a: String, _ b: String, _ r: CGRect, _ y: CGFloat) { let w = c.text(b, num, P.ink, x: r.maxX - 14, y: y, .right); c.text(a, small, P.dim, x: r.minX + 14, y: y, max: r.width - w - 36) }
        var ly = driveBar.maxY + (m.swap_used > 0 ? 82 : 60)
        let others = h.volumes.filter { $0.mount != "/" && $0.worthShowing }.sorted { ($0.local ? 0 : 1, $0.name.hasSuffix("$") ? 1 : 0, $0.name) < ($1.local ? 0 : 1, $1.name.hasSuffix("$") ? 1 : 0, $1.name) }
        for (i, v) in others.enumerated() where ly < disk.maxY - 9 && !others.prefix(i).contains(where: { $0.shares(diskWith: v) }) { pair(v.name, Fmt.storage(v.free) + " free", disk, ly); ly += 18 }
        if net.maxY - net.minY > 150 { let real = h.links.filter(\.outside); pair("Received", Fmt.storage(real.reduce(0) { $0 + $1.rx }), net, net.minY + 107); if net.maxY - net.minY > 168 { pair("Sent", Fmt.storage(real.reduce(0) { $0 + $1.tx }), net, net.minY + 125) } }
        c.text("Network", head, P.ink, x: net.minX + 14, y: net.minY + 24)
        let live = h.links.filter { $0.name.hasPrefix("en") && $0.up }.max { $0.inRate + $0.outRate + Float($0.rx % 97) / 1e6 < $1.inRate + $1.outRate + Float($1.rx % 97) / 1e6 }
        let outside = s.connections.filter { !$0.local && !$0.listening && $0.rport > 0 }.count, doors = Set(s.connections.filter { $0.listening }.map { "\($0.lport)/\($0.pid)" }).count
        for (i, t) in [live.map { Links.kind($0.name) } ?? "Not connected", Fmt.plural(outside, "connection"), Fmt.plural(doors, "port") + " listening"].enumerated() { c.text(t, small, P.dim, x: net.minX + 14, y: net.minY + 46 + CGFloat(i) * 18, max: net.width - 28) }

        // Pipes and what they carry
        if !real { for p in pipes { c.fill(p, P.well); c.hair(x0: p.minX, x1: p.maxX, y: p.minY, P.rule); c.hair(x0: p.minX, x1: p.maxX, y: p.maxY - 1, P.rule) } }
        func rate(_ i: Int, _ v: String, _ u: String, below: Bool) {
            let p = pipes[i], x = p.midX; if below { c.text(v, Type.din(14), P.ink, x: x, y: p.maxY + 15, .center); c.text(u, Type.text(10.5), P.dim, x: x, y: p.maxY + 28, .center) }
            else { c.text(v, Type.din(14), P.ink, x: x, y: p.minY - 18, .center); c.text(u, Type.text(10.5), P.dim, x: x, y: p.minY - 5, .center) }
        }
        func gb(_ v: Float) -> (String, String) { v < 0 ? ("–", "") : (Fmt.fix(Double(v), v < 10 ? 1 : 0), "GB/s") }
        let r0 = gb(h.memRead), r1 = gb(h.memWrite), d0 = Fmt.rateParts(h.diskRead), d1 = Fmt.rateParts(h.diskWrite), n0 = Fmt.rateParts(h.netIn), n1 = Fmt.rateParts(h.netOut)
        rate(0, r0.0, r0.1, below: false); rate(1, r1.0, r1.1, below: true)
        rate(2, d0.0, d0.1.isEmpty ? "read" : d0.1, below: false); rate(3, d1.0, d1.1.isEmpty ? "written" : d1.1, below: true)
        rate(4, n0.0, n0.1.isEmpty ? "in" : n0.1, below: false); rate(5, n1.0, n1.1.isEmpty ? "out" : n1.1, below: true)

        // Cooling and power, along the bottom
        var x = chip.minX + CGFloat(fans.count) * 30 + (fans.isEmpty ? 0 : 8)
        func readout(_ v: String, _ note: String) { let a = c.text(v, Type.din(14), P.ink, x: x, y: strip + 13), b = c.text(note, Type.text(11), P.dim, x: x, y: strip + 27); x += max(a, b) + 30 }
        if !h.fans.isEmpty { readout(Fmt.fix(Double(h.fans.map(\.rpm).max() ?? 0), 0) + " rpm", h.fans.count > 1 ? "faster of \(h.fans.count) fans" : "fan") }
        readout(["Running freely", "Slowed a little", "Slowed by heat", "Badly slowed", "Asleep"][clamp(h.thermal, 0, 4)], h.heat.gpu.isFinite ? "graphics at " + Fmt.celsius(h.heat.gpu) : "by temperature")
        if h.totalWatts.isFinite && h.totalWatts > 0 { readout(Fmt.watts(h.totalWatts), h.battery.plugged && h.battery.adapter_watts > 0 ? "of a \(h.battery.adapter_watts) W adapter" : "for the whole Mac") }
        if h.battery.present { readout("\(h.battery.percent)% battery", h.battery.charging ? "charging" : h.battery.plugged ? "plugged in" : h.battery.minutes_left > 0 ? Fmt.duration(Double(h.battery.minutes_left) * 60) + " left" : "on battery") }
        overlay.needsDisplay = true
    }

    /// Lettering that sits on top of the memory layers.
    private lazy var overlay: Labels = { let l = Labels(); l.owner = self; addSubview(l); l.frame = bounds; return l }()
    private final class Labels: Board {
        weak var owner: Mimic?
        private var pad: CGFloat { (owner?.tight == true ? 9 : 12) + (owner?.real == true ? 3 : 0) }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func paint(_ c: CGContext) {
            guard let o = owner else { return }; let m = Store.shared.host.memory, t = o.tank, room = o.bore, total = CGFloat(max(m.total, 1)); var y = room.maxY
            for (i, (n, v)) in [("Wired", m.wired), ("Apps", m.app), ("Compressed", m.compressed), ("Cached files", m.cached)].enumerated() {
                let q = CGFloat(v) / total * room.height, mid = y - q / 2; y -= q; if q < (o.real ? 21 : 17) { continue }
                let bg = P.memory[i].components ?? [0, 0, 0], light = 0.299 * bg[0] + 0.587 * bg[1] + 0.114 * bg[2] > 0.52, dark = o.real ? o.pales(i, mid) : light, ink = dark ? CGColor.hex(0x0C1A24) : CGColor.hex(0xF6FAFD)
                let s: CGFloat = o.tight ? 11 : 11.5, f = Type.digits(s, .semibold), b = CGContext.middle(f, mid), w = c.text(Fmt.memory(v), f, ink, x: t.maxX - pad, y: b, .right); c.text(n, Type.text(s), ink, x: t.minX + pad, y: b, max: t.width - w - pad * 2 - 4)
            }
        }
    }
    /// Whether lettering at this height needs dark ink. Close to the middle it stays as it was, so that it does not flicker.
    private func pales(_ i: Int, _ y: CGFloat) -> Bool { let t = jar.tone(y - tank.minY, over: P.ground); if abs(t - 0.53) > 0.02 { pale[i] = t > 0.53 }; return pale[i] }
    override func setFrameSize(_ n: NSSize) { super.setFrameSize(n); overlay.frame = CGRect(origin: .zero, size: n) }

    /// What the Mac is doing, and who is asking for it. The brief form is for the panel under the menu bar.
    static func sentence(brief: Bool = false) -> String {
        let s = Store.shared, h = s.host, gpu = h.gpuPresent ? h.gpu.utilization : 0, load = max(h.cpu, gpu), onGPU = gpu > h.cpu, r: Resource = onGPU ? .gpu : .cpu, top = s.top(r, 2)
        guard load >= 5, let a = top.first else { return brief ? "Next to nothing to do" : "Next to nothing to do." }
        let part = onGPU ? "graphics" : "processor"; if brief { return "Busiest: \(a.name), on the \(part)" }
        let mine = onGPU ? a.value(r) : a.value(r) / Float(s.coreCount), alone = mine > load * 0.6 || top.count < 2 || top[1].value(r) <= 0      // in percent of the whole part, like the load
        if alone { return mine > 50 ? "\(a.name) is using most of the \(part)." : "\(a.name) is doing the most work." }
        return "\(a.name) and \(top[1].name) " + (load >= 50 ? "are keeping the \(part) busy." : "are doing the most work.")
    }

    // MARK: Pressing a part opens its page

    private func part(_ p: CGPoint) -> PageID? {
        if tank.contains(p) { return .memory }; if disk.contains(p) { return .disk }; if net.contains(p) { return .network }
        if chip.contains(p) { return p.y > cpuBox.maxY + 30 ? .gpu : .cpu }; if p.y > strip && p.x > chip.minX { return .energy }; return nil
    }
    override func mouseUp(with e: NSEvent) { if let g = part(convert(e.locationInWindow, from: nil)) { onPick?(g) } }
    override func resetCursorRects() { for r in [tank, disk, net, chip] { addCursorRect(r, cursor: .pointingHand) } }
    override var mouseDownCanMoveWindow: Bool { false }
}

enum Links {
    private static var names: [String: String] = [:], kinds: [String: String] = [:]
    /// Just "Wi-Fi" or "Ethernet", for tight places.
    static func kind(_ bsd: String) -> String { let n = name(bsd); return kinds[bsd] ?? n }
    /// "en0" becomes "Wi-Fi", as System Settings would call it.
    static func name(_ bsd: String) -> String {
        if names.isEmpty, let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for i in all { if let b = SCNetworkInterfaceGetBSDName(i) as String?, let n = SCNetworkInterfaceGetLocalizedDisplayName(i) as String? { names[b] = n
                switch SCNetworkInterfaceGetInterfaceType(i) { case kSCNetworkInterfaceTypeIEEE80211?: kinds[b] = "Wi-Fi"; case kSCNetworkInterfaceTypeEthernet?: kinds[b] = "Ethernet"; default: break } } }
        }
        if let n = names[bsd] { return n }
        return bsd.hasPrefix("utun") ? "VPN tunnel" : bsd.hasPrefix("awdl") ? "AirDrop link" : bsd.hasPrefix("llw") ? "Low-latency Wi-Fi" : bsd.hasPrefix("bridge") ? "Bridge" : bsd.hasPrefix("lo") ? "This Mac only" : bsd.hasPrefix("ap") ? "Hotspot" : bsd.hasPrefix("vmenet") || bsd.hasPrefix("vnic") ? "Virtual machine" : bsd
    }
}
