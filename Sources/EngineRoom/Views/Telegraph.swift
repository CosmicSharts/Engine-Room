//  Telegraph.swift
//  An engine order telegraph: the brass and enamel dial that carried orders from a ship's bridge.
//  Here the engines answer back. Also used for the app icon and the menu bar.

import AppKit

enum Telegraph {
    static let orders = ["Standing by", "Dead slow", "Slow ahead", "Half ahead", "Full ahead"]
    private static let engraved = ["STAND BY", "DEAD SLOW", "SLOW", "HALF", "FULL"]
    private static let edges: [Float] = [0, 5, 25, 50, 80, 100]
    static let sweep: CGFloat = 130                                              // degrees either side of straight up

    static func order(_ load: Float) -> Int { for i in 0..<5 where load < edges[i + 1] { return i }; return 4 }
    /// Degrees clockwise from straight up. Each order gets an equal slice of the dial.
    static func angle(_ load: Float) -> CGFloat {
        let v = clamp(load, 0, 100), i = order(v), lo = edges[i], hi = edges[i + 1]
        return -sweep + sweep * 2 / 5 * (CGFloat(i) + CGFloat((v - lo) / (hi - lo)))
    }
    static func point(_ center: CGPoint, _ r: CGFloat, _ degrees: CGFloat) -> CGPoint {
        let a = degrees * .pi / 180; return CGPoint(x: center.x + r * sin(a), y: center.y - r * cos(a))
    }
    private static func gradient(_ colors: [CGColor], _ at: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: at)! }

    /// Everything that does not move. The context is flipped, as in a view.
    static func face(_ c: CGContext, _ box: CGRect, lettering: Bool = true) {
        let R = box.width / 2, o = CGPoint(x: box.midX, y: box.midY)
        func ring(_ r: CGFloat) -> CGRect { CGRect(x: o.x - r, y: o.y - r, width: r * 2, height: r * 2) }
        // Bezel
        c.saveGState(); c.addEllipse(in: ring(R)); c.clip()
        c.drawLinearGradient(gradient([.hex(0xF3DFA6), .hex(0xC99F4B), .hex(0x8A6526), .hex(0xD9B567), .hex(0x7A5820)], [0, 0.28, 0.55, 0.78, 1]), start: CGPoint(x: o.x - R * 0.6, y: o.y - R), end: CGPoint(x: o.x + R * 0.6, y: o.y + R), options: [])
        c.restoreGState()
        c.setStrokeColor(.hex(0x5A4116, 0.7)); c.setLineWidth(max(0.5, R * 0.008)); c.strokeEllipse(in: ring(R - R * 0.004)); c.strokeEllipse(in: ring(R * 0.905))
        // Enamel
        c.saveGState(); c.addEllipse(in: ring(R * 0.9)); c.clip()
        c.drawRadialGradient(gradient([.hex(0x2A6653), .hex(0x1D4C3E), .hex(0x123429)], [0, 0.62, 1]), startCenter: CGPoint(x: o.x - R * 0.18, y: o.y - R * 0.25), startRadius: 0, endCenter: o, endRadius: R * 0.95, options: [])
        c.restoreGState()
        // Slices
        let cream = CGColor.hex(0xF4ECD8), slice = sweep * 2 / 5
        c.setStrokeColor(cream.alpha(0.8)); c.setLineWidth(max(0.6, R * 0.011))
        for i in 0...5 { let a = -sweep + CGFloat(i) * slice; c.move(to: point(o, R * 0.47, a)); c.addLine(to: point(o, R * 0.86, a)) }
        c.strokePath()
        func arc(_ r: CGFloat) { let p = CGMutablePath(); for k in 0...80 { let q = point(o, r, -sweep + sweep * 2 * CGFloat(k) / 80); if k == 0 { p.move(to: q) } else { p.addLine(to: q) } }; c.addPath(p); c.strokePath() }
        arc(R * 0.86); arc(R * 0.47)
        // The last slice is the one to watch
        let p = CGMutablePath(); for k in 0...20 { let q = point(o, R * 0.86, sweep - slice + slice * CGFloat(k) / 20); if k == 0 { p.move(to: q) } else { p.addLine(to: q) } }
        for k in stride(from: 20, through: 0, by: -1) { p.addLine(to: point(o, R * 0.8, sweep - slice + slice * CGFloat(k) / 20)) }
        p.closeSubpath(); c.addPath(p); c.setFillColor(.hex(0xE5481A, 0.95)); c.fillPath()
        guard lettering else { return }
        for i in 0..<5 {
            let words = engraved[i].split(separator: " ").map(String.init), mid = -sweep + (CGFloat(i) + 0.5) * slice, size = R * 0.118
            if words.count == 2 { curve(c, words[0], o, R * 0.7, mid, size, cream); curve(c, words[1], o, R * 0.56, mid, size, cream) } else { curve(c, words[0], o, R * 0.62, mid, size * 1.12, cream) }
        }
    }
    /// Lettering set along an arc, upright at its middle.
    private static func curve(_ c: CGContext, _ s: String, _ o: CGPoint, _ r: CGFloat, _ mid: CGFloat, _ size: CGFloat, _ color: CGColor) {
        let f = Type.din(size), widths = s.map { Ink.width(String($0), f) + size * 0.03 }, total = widths.reduce(0, +)
        var a = mid - total / 2 / r * 180 / .pi
        for (ch, w) in zip(s, widths) {
            let turn = a + w / 2 / r * 180 / .pi, at = point(o, r, turn)
            c.saveGState(); c.translateBy(x: at.x, y: at.y); c.rotate(by: turn * .pi / 180); c.text(String(ch), f, color, x: 0, y: f.cap / 2, .center); c.restoreGState()
            a += w / r * 180 / .pi
        }
    }
    /// The handle, pointing straight up; turn the context or layer to aim it.
    static func pointer(_ c: CGContext, _ box: CGRect, broad: CGFloat = 1) {
        let R = box.width / 2, o = CGPoint(x: box.midX, y: box.midY), a = R * 0.075 * broad, b = R * 0.042 * broad, d = R * 0.062 * broad
        let p = CGMutablePath()
        p.move(to: CGPoint(x: o.x, y: o.y - R * 0.84)); p.addLine(to: CGPoint(x: o.x + a, y: o.y - R * 0.62)); p.addLine(to: CGPoint(x: o.x + b, y: o.y - R * 0.6))
        p.addLine(to: CGPoint(x: o.x + d, y: o.y)); p.addLine(to: CGPoint(x: o.x - d, y: o.y)); p.addLine(to: CGPoint(x: o.x - b, y: o.y - R * 0.6)); p.addLine(to: CGPoint(x: o.x - a, y: o.y - R * 0.62)); p.closeSubpath()
        c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: R * 0.02), blur: R * 0.04, color: CGColor(gray: 0, alpha: 0.5)); c.addPath(p); c.setFillColor(.hex(0xC99F4B)); c.fillPath(); c.restoreGState()
        c.saveGState(); c.addPath(p); c.clip()
        c.drawLinearGradient(gradient([.hex(0x9A7430), .hex(0xF6E3AE), .hex(0xC2963F), .hex(0x7E5B22)], [0, 0.42, 0.6, 1]), start: CGPoint(x: o.x - a, y: 0), end: CGPoint(x: o.x + a, y: 0), options: []); c.restoreGState()
        // Hub
        let h = R * 0.17, hub = CGRect(x: o.x - h, y: o.y - h, width: h * 2, height: h * 2)
        c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: R * 0.015), blur: R * 0.05, color: CGColor(gray: 0, alpha: 0.5)); c.setFillColor(.hex(0xB08636)); c.fillEllipse(in: hub); c.restoreGState()
        c.saveGState(); c.addEllipse(in: hub); c.clip()
        c.drawRadialGradient(gradient([.hex(0xF6E3AE), .hex(0xC99F4B), .hex(0x7E5B22)], [0, 0.5, 1]), startCenter: CGPoint(x: o.x - h * 0.3, y: o.y - h * 0.35), startRadius: 0, endCenter: o, endRadius: h, options: []); c.restoreGState()
        c.setStrokeColor(.hex(0x5A4116, 0.6)); c.setLineWidth(max(0.4, R * 0.008)); c.strokeEllipse(in: hub.insetBy(dx: h * 0.34, dy: h * 0.34))
    }
    /// The app icon: the dial set in an iron plate with a bolt in each corner. `box` is the full square.
    static func plate(_ c: CGContext, _ box: CGRect) {
        let u = box.width / 1024, r = CGRect(x: box.minX + 100 * u, y: box.minY + 100 * u, width: 824 * u, height: 824 * u), shape = CGPath(roundedRect: r, cornerWidth: 186 * u, cornerHeight: 186 * u, transform: nil)
        c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 24 * u, color: CGColor(gray: 0, alpha: 0.35)); c.addPath(shape); c.setFillColor(.hex(0x1B2C27)); c.fillPath(); c.restoreGState()
        c.saveGState(); c.addPath(shape); c.clip()
        c.drawLinearGradient(gradient([.hex(0x40564E), .hex(0x263A34), .hex(0x14211D)], [0, 0.45, 1]), start: CGPoint(x: r.midX, y: r.minY), end: CGPoint(x: r.midX, y: r.maxY), options: [])
        c.setStrokeColor(.hex(0x7E968C, 0.55)); c.setLineWidth(6 * u); c.addPath(CGPath(roundedRect: r.insetBy(dx: 4 * u, dy: 4 * u), cornerWidth: 182 * u, cornerHeight: 182 * u, transform: nil)); c.strokePath(); c.restoreGState()
        for (dx, dy) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
            let o = CGPoint(x: r.midX + dx * 306 * u, y: r.midY + dy * 306 * u), b = CGRect(x: o.x - 27 * u, y: o.y - 27 * u, width: 54 * u, height: 54 * u)
            c.saveGState(); c.addEllipse(in: b); c.clip(); c.drawRadialGradient(gradient([.hex(0xF3DFA6), .hex(0xB58A3A), .hex(0x6E5220)], [0, 0.55, 1]), startCenter: CGPoint(x: o.x - 9 * u, y: o.y - 11 * u), startRadius: 0, endCenter: o, endRadius: 28 * u, options: []); c.restoreGState()
            c.setStrokeColor(.hex(0x0E1815, 0.7)); c.setLineWidth(5 * u); c.strokeEllipse(in: b)
        }
        face(c, CGRect(x: r.midX - 338 * u, y: r.midY - 338 * u, width: 676 * u, height: 676 * u), lettering: box.width >= 200)
    }
    static func plateHand(_ c: CGContext, _ box: CGRect, load: Float) {
        let u = box.width / 1024; c.saveGState(); c.translateBy(x: box.midX, y: box.midY); c.rotate(by: angle(load) * .pi / 180); pointer(c, CGRect(x: -338 * u, y: -338 * u, width: 676 * u, height: 676 * u), broad: 1.12); c.restoreGState()
    }
    /// The icon for the smallest sizes, where bolts, lettering and fine lines would only be noise: ring, face, red sector and pointer.
    static func badge(_ c: CGContext, _ box: CGRect, load: Float) {
        let u = box.width / 1024, tiny = box.width < 24, r = box.insetBy(dx: (tiny ? 32 : 76) * u, dy: (tiny ? 32 : 76) * u), k = r.width * 0.226, o = CGPoint(x: r.midX, y: r.midY), R = r.width * 0.43
        let shape = CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)
        c.saveGState(); c.addPath(shape); c.clip(); c.drawLinearGradient(gradient([.hex(0x48615A), .hex(0x1A2B26)], [0, 1]), start: CGPoint(x: r.midX, y: r.minY), end: CGPoint(x: r.midX, y: r.maxY), options: []); c.restoreGState()
        func ring(_ q: CGFloat) -> CGRect { CGRect(x: o.x - q, y: o.y - q, width: q * 2, height: q * 2) }
        c.saveGState(); c.addEllipse(in: ring(R)); c.clip(); c.drawLinearGradient(gradient([.hex(0xF6DFA0), .hex(0xCFA24B), .hex(0xA67C31)], [0, 0.5, 1]), start: CGPoint(x: o.x - R * 0.5, y: o.y - R), end: CGPoint(x: o.x + R * 0.5, y: o.y + R), options: []); c.restoreGState()
        c.setFillColor(.hex(0x1D5143)); c.fillEllipse(in: ring(R * 0.8))
        // Angles here run clockwise from straight up; Core Graphics counts from the right.
        c.setLineWidth(R * 0.2); c.setStrokeColor(.hex(0xF0552A)); c.addArc(center: o, radius: R * 0.66, startAngle: (78 - 90) * .pi / 180, endAngle: (130 - 90) * .pi / 180, clockwise: false); c.strokePath()
        if !tiny { c.setStrokeColor(.hex(0xE9E6D2, 0.75)); c.setLineWidth(R * 0.055); for d in [-130.0, -78, -26, 26] { c.move(to: point(o, R * 0.58, d)); c.addLine(to: point(o, R * 0.76, d)) }; c.strokePath() }
        let a = angle(load); c.setLineCap(.round); c.setLineWidth(R * (tiny ? 0.24 : 0.17)); c.setStrokeColor(.hex(0xFBF0CF)); c.move(to: o); c.addLine(to: point(o, R * 0.6, a)); c.strokePath(); c.setLineCap(.butt)
        c.setFillColor(.hex(0xFBF0CF)); c.fillEllipse(in: ring(R * (tiny ? 0.2 : 0.17)))
    }
    /// The icon in its own light, its pictures kept ready at the size of the Dock: first the plate with its lettering, the plate without, the glass, then the pointer at thirteen angles.
    static func icon(_ c: CGContext, _ box: CGRect, load: Float, plain: Bool) {
        guard Art.has("icon") else { if box.width <= 64 { badge(c, box, load: load) } else { plate(c, box); plateHand(c, box, load: load) }; return }
        let k = box.width / 1024, R = 352 * k, a = angle(load), o = CGPoint(x: box.midX, y: box.midY)
        func lay(_ i: Int, _ w: CGFloat, _ h: CGFloat, _ up: CGFloat, _ turn: CGFloat, broad: CGFloat = 1) { let live = box.width <= 256, fine: CGFloat = turn == 0 ? 1 : 2; guard let p = live ? Art.image("icon", i, CGSize(width: w * R, height: h * R), scale: fine, keep: true) : Art.image("icon", i) else { return }; c.saveGState(); c.translateBy(x: o.x, y: o.y); c.rotate(by: turn * .pi / 180); c.image(p, in: CGRect(x: -w / 2 * R * broad, y: -(h / 2 + up) * R, width: w * R * broad, height: h * R)); c.restoreGState() }
        c.interpolationQuality = .high; c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 26 * k, color: CGColor(gray: 0, alpha: 0.38)); lay(plain ? 1 : 0, 1024 / 352, 1024 / 352, 0, 0); c.restoreGState()
        lay(3 + nearest(a, hands), 0.62, 1.44, 0.26, a, broad: plain ? 1.25 : 1); lay(2, 2, 2, 0, 0)
    }
    /// A bitmap drawn the right way up for views that count from the top.
    static func bitmap(_ px: Int, _ draw: (CGContext, CGRect) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(px)); c.scaleBy(x: 1, y: -1); c.textMatrix = CGAffineTransform(scaleX: 1, y: -1); c.setShouldAntialias(true); draw(c, CGRect(x: 0, y: 0, width: px, height: px)); return c.makeImage()
    }
    /// A flat version for the menu bar: ring, five marks and the pointer.
    static func small(_ side: CGFloat, load: Float, color: NSColor = .black) -> NSImage {
        let i = NSImage(size: NSSize(width: side, height: side), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let o = CGPoint(x: r.midX, y: r.midY), R = side / 2 - 0.9
            c.setStrokeColor(color.cgColor); c.setFillColor(color.cgColor); c.setLineWidth(1.4); c.strokeEllipse(in: CGRect(x: o.x - R, y: o.y - R, width: R * 2, height: R * 2))
            c.setLineWidth(1); for k in 0...5 { let a = -sweep + CGFloat(k) * sweep * 2 / 5; c.move(to: point(o, R * 0.68, a)); c.addLine(to: point(o, R * 0.98, a)) }; c.strokePath()
            let a = angle(load); c.setLineWidth(1.9); c.setLineCap(.round); c.move(to: o); c.addLine(to: point(o, R * 0.66, a)); c.strokePath()
            c.fillEllipse(in: CGRect(x: o.x - 1.7, y: o.y - 1.7, width: 3.4, height: 3.4)); return true
        }
        i.isTemplate = true; return i
    }
}

/// Where each picture of the photo-real telegraph lies in its file, and how much of the dial it covers. One unit is the radius of the dial.
extension Telegraph {
    static let art = "telegraph", hands = 13, lights = 9
    enum Part { case base, glass, mark(Resource, CGFloat), hand(CGFloat) }
    /// Marks and the hand were pictured at many angles, each with the light falling from the same side. This picks the nearest.
    fileprivate static func nearest(_ degrees: CGFloat, _ n: Int) -> Int { Int((clamp((degrees + sweep) / (2 * sweep), 0, 1) * CGFloat(n - 1)).rounded()) }
    static func index(_ p: Part) -> Int {
        switch p {
        case .base: 0
        case .glass: 1
        case .mark(let r, let d): 2 + (r == .cpu ? 0 : r == .gpu ? 1 : 2) * lights + nearest(d, lights)
        case .hand(let d): 2 + 3 * lights + nearest(d, hands)
        }
    }
    /// Width, height and how far its middle lies above the middle of the dial.
    static func extent(_ p: Part) -> (w: CGFloat, h: CGFloat, up: CGFloat) {
        switch p { case .base: (2.4, 2.4, 0); case .glass: (2, 2, 0); case .mark: (0.30, 0.36, 0.99); case .hand: (0.62, 1.44, 0.26) }
    }
    /// The whole instrument drawn into a picture, for places where it does not move by itself.
    static func instrument(_ c: CGContext, center o: CGPoint, radius R: CGFloat, load: Float) {
        guard Art.has(art) else { let b = CGRect(x: o.x - R, y: o.y - R, width: 2 * R, height: 2 * R); face(c, b); c.saveGState(); c.translateBy(x: o.x, y: o.y); c.rotate(by: angle(load) * .pi / 180); pointer(c, CGRect(x: -R, y: -R, width: 2 * R, height: 2 * R)); c.restoreGState(); return }
        for (p, turn) in [(Part.base, 0), (.hand(angle(load)), angle(load)), (.glass, 0)] as [(Part, CGFloat)] {
            guard let i = Art.image(art, index(p)) else { continue }; let e = extent(p); c.saveGState(); c.translateBy(x: o.x, y: o.y); c.rotate(by: turn * .pi / 180); c.image(i, in: CGRect(x: -e.w / 2 * R, y: -(e.h / 2 + e.up) * R, width: e.w * R, height: e.h * R)); c.restoreGState()
        }
    }
}

/// The dial with a pointer that swings to the load, and a rider on the rim for each part of the Mac.
final class TelegraphView: Board {
    private let faceLayer = CALayer(), hand = CALayer(), glass = CALayer()
    private var marks: [(Resource, CALayer)] = []
    private var drawn = CGSize.zero, drawnScale: CGFloat = 0, drawnDark = false, R: CGFloat = 0, shown: [ObjectIdentifier: Int] = [:]
    private(set) var load: Float = 0
    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.addSublayer(faceLayer)
        for r in [Resource.memory, .gpu, .cpu] { let l = CALayer(); layer?.addSublayer(l); marks.append((r, l)) }
        layer?.addSublayer(hand); layer?.addSublayer(glass); setAccessibilityElement(true); setAccessibilityRole(.levelIndicator); setAccessibilityLabel("Engine telegraph")
    }
    required init?(coder: NSCoder) { fatalError() }
    private func image(_ size: CGSize, _ scale: CGFloat, _ draw: (CGContext) -> Void) -> CGImage? {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: scale, y: -scale); c.textMatrix = CGAffineTransform(scaleX: 1, y: -1); draw(c); return c.makeImage()
    }
    private var real: Bool { Art.has(Telegraph.art) }
    override func layout() {
        super.layout()
        let s = window?.backingScaleFactor ?? 2, b = CGRect(origin: .zero, size: bounds.size)
        guard b.width > 20, drawn != b.size || drawnScale != s || drawnDark != P.dark else { return }
        let keep = Slate.hurry && real && drawn != .zero && drawnScale == s && drawnDark == P.dark                    // while the window is being pulled the pictures at hand stretch along
        if !keep { drawn = b.size; drawnScale = s; drawnDark = P.dark; shown = [:] }; R = min(b.width, b.height) / 2 - 4
        CATransaction.begin(); CATransaction.setDisableActions(true); let o = CGPoint(x: b.midX, y: b.midY)
        func seat(_ l: CALayer, _ p: Telegraph.Part) { let e = Telegraph.extent(p); l.transform = CATransform3DIdentity; l.anchorPoint = CGPoint(x: 0.5, y: (e.h / 2 + e.up) / e.h); l.bounds = CGRect(x: 0, y: 0, width: e.w * R, height: e.h * R); l.position = o; l.contentsScale = s }
        if real {
            seat(faceLayer, .base); seat(glass, .glass); seat(hand, .hand(0)); for (r, l) in marks { seat(l, .mark(r, 0)) }
            if !keep { faceLayer.contents = Art.image(Telegraph.art, Telegraph.index(.base), faceLayer.bounds.size, scale: s); glass.contents = Art.image(Telegraph.art, Telegraph.index(.glass), glass.bounds.size, scale: s) }
        } else {
            let dial = CGRect(x: o.x - R, y: o.y - R, width: 2 * R, height: 2 * R); for l in [faceLayer, hand] + marks.map(\.1) { l.transform = CATransform3DIdentity; l.anchorPoint = CGPoint(x: 0.5, y: 0.5); l.frame = b; l.contentsScale = s }
            faceLayer.contents = image(b.size, s) { Telegraph.face($0, dial) }; hand.contents = image(b.size, s) { Telegraph.pointer($0, dial) }
            for (r, l) in marks { l.contents = image(b.size, s) { c in c.setFillColor(P.hue(r)); let a = CGPoint(x: o.x, y: o.y - self.R * 0.88); c.move(to: a); c.addLine(to: CGPoint(x: a.x + 5.5, y: a.y - 9)); c.addLine(to: CGPoint(x: a.x - 5.5, y: a.y - 9)); c.fillPath() } }
        }
        CATransaction.commit(); aim(animated: false)
    }
    override func restyle() { needsLayout = true }
    override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); needsLayout = true }
    override func dropPicture() { super.dropPicture(); for l in [faceLayer, glass, hand] + marks.map(\.1) { l.contents = nil }; drawn = .zero; shown = [:] }
    private var target: [Resource: Float] = [:]
    func set(cpu: Float, gpu: Float, memory: Float) {
        load = max(cpu, gpu); target = [.cpu: cpu, .gpu: gpu, .memory: memory]; if drawn == .zero { needsLayout = true } else { aim(animated: true) }
        setAccessibilityValue("\(Telegraph.orders[Telegraph.order(load)]), \(Int(load))%")
    }
    /// Turns a layer, and gives it the picture taken with the light on that side.
    private func turn(_ l: CALayer, _ p: Telegraph.Part, to degrees: CGFloat, animated: Bool) {
        // Layers here share the view's flipped geometry, so a positive angle turns clockwise.
        let old = (l.presentation() ?? l).value(forKeyPath: "transform.rotation.z") as? CGFloat ?? 0, new = degrees * .pi / 180, moves = animated && !reduceMotion && abs(old - new) > 0.004
        CATransaction.begin(); CATransaction.setDisableActions(true); l.setValue(new, forKeyPath: "transform.rotation.z")
        if real, R > 0 { let i = Telegraph.index(p); if shown[ObjectIdentifier(l)] != i, let n = Art.image(Telegraph.art, i, l.bounds.size, scale: drawnScale) {
            if moves, let was = l.contents { let f = CABasicAnimation(keyPath: "contents"); f.fromValue = was; f.toValue = n; f.duration = 0.5; l.add(f, forKey: "light") }; l.contents = n; shown[ObjectIdentifier(l)] = i } }
        CATransaction.commit()
        guard moves else { l.removeAnimation(forKey: "turn"); return }
        let a = CASpringAnimation(keyPath: "transform.rotation.z"); a.fromValue = old; a.toValue = new; a.mass = 1; a.stiffness = 70; a.damping = 11; a.duration = min(a.settlingDuration, 1.4)
        l.add(a, forKey: "turn")
    }
    private func aim(animated: Bool) { let a = Telegraph.angle(load); turn(hand, .hand(a), to: a, animated: animated); for (r, l) in marks { let d = Telegraph.angle(target[r] ?? 0); turn(l, .mark(r, d), to: d, animated: animated) } }
    override func paint(_ c: CGContext) {}
}
