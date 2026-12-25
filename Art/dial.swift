//  dial.swift
//  Draws the enamel artwork of the telegraph as flat maps for the 3D model: colour, and how high each part stands.
//  swift dial.swift <folder> [plain]: plain leaves out the lettering and the finer scale, for the icon at small sizes

import AppKit

let plain = CommandLine.arguments.contains("plain"), bold = plain ? 2.0 : 1.0
let out = URL(fileURLWithPath: CommandLine.arguments[1]), N = 3200, sweep = 130.0, words = ["STAND BY", "DEAD SLOW", "SLOW", "HALF", "FULL"]
let U = Double(N) / 1.8                                                   // pixels to one dial radius; the picture spans 0.9 either side
func context(_ gray: Bool) -> CGContext {
    let c = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: 0, space: gray ? CGColorSpace(name: CGColorSpace.linearGray)! : CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.translateBy(x: Double(N) / 2, y: Double(N) / 2); return c
}
func hex(_ h: Int) -> CGColor { CGColor(srgbRed: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, alpha: 1) }
func at(_ r: Double, _ deg: Double) -> CGPoint { let a = deg * .pi / 180; return CGPoint(x: r * U * sin(a), y: r * U * cos(a)) }
func ring(_ c: CGContext, _ r: Double, _ from: Double, _ to: Double, _ w: Double) { c.setLineWidth(w * U); c.setLineCap(.butt); c.addArc(center: .zero, radius: r * U, startAngle: (90 - from) * .pi / 180, endAngle: (90 - to) * .pi / 180, clockwise: true); c.strokePath() }
func curve(_ c: CGContext, _ s: String, _ r: Double, _ mid: Double, _ size: Double, _ color: CGColor, track: Double = 0.03, inward: Bool = false) {
    let f = NSFont(name: "DINAlternate-Bold", size: size * U)!, a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor(cgColor: color)!]
    let lines = s.map { CTLineCreateWithAttributedString(NSAttributedString(string: String($0), attributes: a)) }, w = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) + size * U * track }, total = w.reduce(0, +)
    let sign = inward ? -1.0 : 1.0; var t = mid - sign * total / 2 / (r * U) * 180 / .pi
    for (l, x) in zip(lines, w) {
        let turn = t + sign * x / 2 / (r * U) * 180 / .pi, p = at(r, turn); c.saveGState(); c.translateBy(x: p.x, y: p.y); c.rotate(by: -(turn + (inward ? 180 : 0)) * .pi / 180)
        c.textMatrix = .identity; c.textPosition = CGPoint(x: -(x - size * U * track) / 2, y: -Double(f.capHeight) / 2); CTLineDraw(l, c); c.restoreGState(); t += sign * x / (r * U) * 180 / .pi
    }
}
func art(_ c: CGContext, ground: CGColor, cream: CGColor, red: CGColor) {
    c.setFillColor(ground); c.fill(CGRect(x: -N, y: -N, width: 2 * N, height: 2 * N))
    let slice = sweep * 2 / 5
    c.setStrokeColor(red); ring(c, plain ? 0.775 : 0.812, sweep - slice + 0.5, sweep - 0.5, plain ? 0.125 : 0.05)
    c.setStrokeColor(cream); ring(c, 0.845, -sweep - 0.32 * bold, sweep + 0.32 * bold, 0.0105 * bold); ring(c, 0.47, -sweep - 0.55 * bold, sweep + 0.55 * bold, 0.0105 * bold)
    for i in 0...5 { let a = -sweep + Double(i) * slice; c.setLineWidth(0.0105 * bold * U); c.move(to: at(0.47, a)); c.addLine(to: at(0.845, a)); c.strokePath() }
    if plain { return }
    // A finer scale inside the rim, ten steps to an order
    for i in 0...50 where i % 10 != 0 { let a = -sweep + Double(i) * slice / 10; c.setLineWidth((i % 5 == 0 ? 0.0075 : 0.005) * U); c.move(to: at(i % 5 == 0 ? 0.795 : 0.815, a)); c.addLine(to: at(0.841, a)); c.strokePath() }
    for i in 0..<5 { let w = words[i].split(separator: " ").map(String.init), m = -sweep + (Double(i) + 0.5) * slice
        if w.count == 2 { curve(c, w[0], 0.692, m, 0.118, cream); curve(c, w[1], 0.555, m, 0.118, cream) } else { curve(c, w[0], 0.622, m, 0.134, cream) } }
    curve(c, "ENGINE ROOM", 0.72, 180, 0.052, cream, track: 0.24, inward: true)
}
func save(_ c: CGContext, _ n: String) { try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(n)) }
let a = context(false); art(a, ground: hex(0x15503F), cream: hex(0xFFFAEC), red: hex(0xDE3A10)); save(a, "dial-colour.png")
let white = CGColor(gray: 1, alpha: 1), black = CGColor(gray: 0, alpha: 1)
let h = context(true); art(h, ground: black, cream: white, red: CGColor(gray: 0.8, alpha: 1)); save(h, "dial-height.png")
let g = context(true); art(g, ground: black, cream: white, red: black); save(g, "dial-letters.png")
let q = context(true); art(q, ground: black, cream: black, red: white); save(q, "dial-red.png")
