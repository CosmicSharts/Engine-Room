//  pack.swift
//  Gathers finished renders into one file the app can read from, without losing anything: pack <out.parts> <pictures...>
//
//  A picture is one of:
//    file.png                        as it is
//    screen:file.png                 light on black, such as a reflection, made into light on nothing; screen*0.4: takes 40% of it
//    soft*0.05*1.5:file.png          faded out over the outer 5% so that its frame never shows, with shadows made 1.5 times as deep
//    matte:pale.png,dark.png@RRGGBB  the same part on a pale and on a dark ground. What changes between the two is what can
//                                    be seen through, so glass stays glass, shadows stay shadows, and on the app's own
//                                    ground, RRGGBB, the part looks exactly as it was pictured. With pale-g0.png and
//                                    dark-g1.png beside them the bare grounds are known. matte*0.1: fades the outer 10% out,
//                                    and @RRGGBB=RRGGBB brings the middle of the part to exactly the second colour; with
//                                    !x,y,w,h,radius after that, only what lies within those pixels, such as the sheet in a frame.
//                                    =RRGGBB*0.5 evens out half of the shading there as well, and *0.5*1 all of the slope across it.
//                                    matte*0.1*1: takes the ground as it was pictured for the app's own, for parts painted like it
//    relief:part.png@RRGGBB=RRGGBB!… the same for a hollow in the wall itself, with the bare wall beside it as part-g0.png, or else
//                                    worked out from the border of the picture. Only what
//                                    lies within the last pixels is solid; the rest is light and shadow. relief*0.1*1.4: with 1.4 times
//                                    the light it was pictured in for the solid part, instead of what brings the wall to the app's colour
//    over:a0,a1,b0,b1@RRGGBB         what has to be laid over part a to turn it into part b: the liquid in a glass, a lamp that is
//                                    lit. over*0.1*0.4: as above, and only 40% of what is faint, such as a coloured shadow, but
//                                    with !x,y,w,h after the colour everything within those pixels is kept
//    coat*2:file.png@RRGGBB          a surface that repeats without a seam, as light and shade to lay over that colour; 2: with twice the relief
//    edge*1:part-0.png@RRGGBB=RRGGBB the edge of a plate that stands on the wall, as a strip one pixel high to lay over wall and plate, whose
//                                    colours these are. The plate is on the left, or with edge*-1 on the right. The bare wall and the bare
//                                    plate stand beside it as part-g0.png and part-h0.png
//    seam*0.5*0.2:pair.png,upper.png,lower.png!back,front   what is left to draw of a border between two liquids once the one fades into
//                                    the other between those rows: fine lines of light and dark, here half as strong at the front as they
//                                    are and a fifth as strong at the back
//  Any of them may end in /x,y,w,h to take only a part of it, in pixels from the top left, and that in ~a,b to fade it out over its
//  first a rows and its last b.
//  With --png <folder> each finished picture is written out as well, to be looked at.

import AppKit
import Compression
import ImageIO
import simd

struct Pic { var w: Int, h: Int, p: [Float] }        // four to a pixel, as stored in the file, 0 to 1
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

func load(_ path: String) -> Pic {
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { fail("cannot read \(path)") }
    let w = i.width, h = i.height; var o = Pic(w: w, h: h, p: [Float](repeating: 0, count: w * h * 4))
    o.p.withUnsafeMutableBytes { b in
        let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 32, bytesPerRow: w * 16, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return o
}
func image(_ a: Pic) -> CGImage {
    var b = [UInt8](repeating: 0, count: a.w * a.h * 4)
    for k in 0..<a.w * a.h { let al = min(max(a.p[k * 4 + 3], 0), 1); for j in 0..<3 { b[k * 4 + j] = UInt8(min(max(a.p[k * 4 + j], 0), al) * 255 + 0.5) }; b[k * 4 + 3] = UInt8(al * 255 + 0.5) }
    let c = CGContext(data: &b, width: a.w, height: a.h, bitsPerComponent: 8, bytesPerRow: a.w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; return c.makeImage()!
}

/// The bare ground of a picture, worked out from its border as a gentle slope of light, so that a lamp nearer to one side does no harm.
func bare(_ a: Pic) -> (Int, Int) -> SIMD3<Float> {
    var n = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 6), r = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 3); let e = max(2, min(a.w, a.h) / 40)
    func terms(_ x: Int, _ y: Int) -> [Double] { let u = Double(x) / Double(a.w) - 0.5, v = Double(y) / Double(a.h) - 0.5; return [1, u, v, u * v, u * u, v * v] }
    for y in 0..<a.h { for x in 0..<a.w where x < e || y < e || x >= a.w - e || y >= a.h - e { let t = terms(x, y); for i in 0..<6 { for j in 0..<6 { n[i][j] += t[i] * t[j] }; for k in 0..<3 { r[k][i] += t[i] * Double(a.p[(y * a.w + x) * 4 + k]) } } } }
    func solve(_ b: [Double]) -> [Double] {
        var m = n, b = b
        for i in 0..<6 { let p = (i..<6).max { abs(m[$0][i]) < abs(m[$1][i]) }!; m.swapAt(i, p); b.swapAt(i, p); for j in i + 1..<6 { let f = m[j][i] / m[i][i]; for k in i..<6 { m[j][k] -= f * m[i][k] }; b[j] -= f * b[i] } }
        var x = [Double](repeating: 0, count: 6); for i in stride(from: 5, through: 0, by: -1) { x[i] = (b[i] - (i + 1..<6).reduce(0) { $0 + m[i][$1] * x[$1] }) / m[i][i] }; return x
    }
    let q = r.map(solve); return { x, y in let t = terms(x, y); var o = SIMD3<Float>(); for k in 0..<3 { o[k] = Float((0..<6).reduce(0) { $0 + q[k][$1] * t[$1] }) }; return o }
}
/// The same from a small picture of the ground alone.
func seen(_ g: Pic, _ w: Int, _ h: Int) -> (Int, Int) -> SIMD3<Float> {
    { x, y in
        let u = max(0, min(Float(g.w - 1), (Float(x) + 0.5) / Float(w) * Float(g.w) - 0.5)), v = max(0, min(Float(g.h - 1), (Float(y) + 0.5) / Float(h) * Float(g.h) - 0.5)), i = min(Int(u), g.w - 2), j = min(Int(v), g.h - 2), s = u - Float(i), t = v - Float(j)
        func at(_ i: Int, _ j: Int) -> SIMD3<Float> { let k = (j * g.w + i) * 4; return SIMD3(g.p[k], g.p[k + 1], g.p[k + 2]) }
        let top = at(i, j) * (1 - s) + at(i + 1, j) * s, low = at(i, j + 1) * (1 - s) + at(i + 1, j + 1) * s; return top * (1 - t) + low * t
    }
}
func rgb(_ hex: Int) -> SIMD3<Float> { SIMD3<Float>(Float(hex >> 16 & 255) / 255, Float(hex >> 8 & 255) / 255, Float(hex & 255) / 255) }
/// Fades a picture out towards its frame, so that the frame never shows.
func fade(_ o: inout Pic, _ edge: Float) {
    let e = max(1, edge * Float(min(o.w, o.h)))
    for y in 0..<o.h { for x in 0..<o.w { let i = (y * o.w + x) * 4, d = min(1, Float(min(x, y, o.w - 1 - x, o.h - 1 - y)) / e), k = d * d * (3 - 2 * d); for j in 0..<4 { o.p[i + j] *= k }; if o.p[i + 3] < 0.008 { for j in 0..<4 { o.p[i + j] = 0 } } } }
}
/// Brings the middle of a solid part to a given colour, and takes out most of the slope of light across it so that lettering has an even ground.
func level(_ o: inout Pic, _ hex: Int, _ core: [Int], _ calm: Float, _ flat: Float) {
    let want = rgb(hex); var at: [(Float, Float, SIMD3<Float>)] = []
    for y in o.h * 3 / 10..<o.h * 7 / 10 { for x in o.w * 3 / 10..<o.w * 7 / 10 where o.p[(y * o.w + x) * 4 + 3] > 0.99 { let i = (y * o.w + x) * 4; at.append((Float(x) / Float(o.w) - 0.5, Float(y) / Float(o.h) - 0.5, SIMD3(o.p[i], o.p[i + 1], o.p[i + 2]))) } }
    guard !at.isEmpty else { return }; let n = Float(at.count), mean = at.reduce(SIMD3<Float>()) { $0 + $1.2 } / n, sx = at.reduce(SIMD3<Float>()) { $0 + $1.0 * ($1.2 - mean) } / at.reduce(0) { $0 + $1.0 * $1.0 }, sy = at.reduce(SIMD3<Float>()) { $0 + $1.1 * ($1.2 - mean) } / at.reduce(0) { $0 + $1.1 * $1.1 }
    for y in 0..<o.h { for x in 0..<o.w { let i = (y * o.w + x) * 4, a = o.p[i + 3]; if a < 0.5 { continue }; let k = min(1, (a - 0.5) / 0.45) * inside(x, y, core), here = mean + flat * (sx * (Float(x) / Float(o.w) - 0.5) + sy * (Float(y) / Float(o.h) - 0.5)); for j in 0..<3 { let v = o.p[i + j] * (1 + k * (want[j] / here[j] - 1)); o.p[i + j] = min(a, v + calm * k * (want[j] * a - v)) } } }
}
/// How far a pixel lies within a rounded rectangle: 1 inside, 0 outside, with a soft edge.
func inside(_ x: Int, _ y: Int, _ c: [Int]) -> Float {
    if c.count < 4 { return 1 }; let r = Float(c.count > 4 ? c[4] : 0), hw = Float(c[2]) / 2, hh = Float(c[3]) / 2, dx = abs(Float(x) + 0.5 - Float(c[0]) - hw) - hw + r, dy = abs(Float(y) + 0.5 - Float(c[1]) - hh) - hh + r
    let d = (max(dx, 0) * max(dx, 0) + max(dy, 0) * max(dy, 0)).squareRoot() + min(max(dx, dy), 0) - r; return min(max(0.5 - d, 0), 1)
}
/// What has to be laid over one part, on a given ground, to make it look like another.
func over(_ a: Pic, _ b: Pic, _ hex: Int, _ faint: Float, _ core: [Int]) -> Pic {
    guard a.w == b.w, a.h == b.h else { fail("the two parts differ in size") }; let g = rgb(hex); var o = a
    for i in stride(from: 0, to: a.p.count, by: 4) {
        var need: Float = 0, was = SIMD3<Float>(), now = SIMD3<Float>()
        for k in 0..<3 { was[k] = a.p[i + k] + (1 - a.p[i + 3]) * g[k]; now[k] = b.p[i + k] + (1 - b.p[i + 3]) * g[k]; need = max(need, now[k] > was[k] ? (now[k] - was[k]) / max(1 - was[k], 0.02) : (was[k] - now[k]) / max(was[k], 0.02)) }
        need = need < 0.014 ? 0 : min(need, 1); var s: Float = 0; if core.count == 4 { let x = i / 4 % a.w, y = i / 4 / a.w, d = min(min(x - core[0], core[0] + core[2] - 1 - x), min(y - core[1], core[1] + core[3] - 1 - y)); s = min(max(Float(d + 3) / 3, 0), 1) } else { s = min(max((need - 0.45) / 0.3, 0), 1) }
        let keep = faint + (1 - faint) * s * s * (3 - 2 * s)
        for k in 0..<3 { o.p[i + k] = need == 0 ? 0 : min(max(now[k] - (1 - need) * was[k], 0), need) * keep }; o.p[i + 3] = need * keep
    }
    return o
}
func matte(_ pale: Pic, _ dark: Pic, _ hex: Int, _ grounds: [Pic], _ alike: Float = 0) -> Pic {
    guard pale.w == dark.w, pale.h == dark.h else { fail("the two pictures differ in size") }
    let g = rgb(hex), b1 = grounds.count == 2 ? seen(grounds[0], pale.w, pale.h) : bare(pale), b2 = grounds.count == 2 ? seen(grounds[1], dark.w, dark.h) : bare(dark); var o = pale
    for y in 0..<pale.h { for x in 0..<pale.w {
        let i = (y * pale.w + x) * 4, u = b1(x, y), v = b2(x, y), c1 = SIMD3(pale.p[i], pale.p[i + 1], pale.p[i + 2]), c2 = SIMD3(dark.p[i], dark.p[i + 1], dark.p[i + 2]), d = c1 - c2, e = u - v
        // How much of the ground shows, for each colour by itself, as a red glass lets nothing but red through
        var each = SIMD3<Float>(); for k in 0..<3 { each[k] = min(max(d[k] / max(e[k], 0.02), 0), 1) }
        let clear = each.sum() / 3; var shown = c1 - each * (u - g); if alike > 0 { shown += alike * (c1 * g / simd_max(u, SIMD3(repeating: 0.02)) - shown) }
        // Almost nothing there: light thrown back on the ground beside a part would look like a halo. Coloured glass is clear too, but it is something.
        if clear > 0.92 { let off = shown - g, far = max(off.max(), -off.min()), t = min((clear - 0.92) / 0.065, 1), f = min(max((far - 0.05) / 0.06, 0), 1), s = t * t * (3 - 2 * t) * (1 - f * f * (3 - 2 * f)); shown += s * (g - shown) }
        // Light added to the ground, such as the glow of a lamp, has to be carried by some opacity of its own.
        var a = 1 - clear; for k in 0..<3 where shown[k] > g[k] { a = max(a, (shown[k] - g[k]) / max(1 - g[k], 0.02)) }; for k in 0..<3 where shown[k] < g[k] { a = max(a, (g[k] - shown[k]) / max(g[k], 0.02)) }
        a = min(a, 1); if a < 0.010 { a = 0 }; let f = shown - (1 - a) * g; for k in 0..<3 { o.p[i + k] = a == 0 ? 0 : min(max(f[k], 0), a) }; o.p[i + 3] = a
    } }
    return o
}
/// Light and shadow on the wall as something to lay over it, whatever stands within the core as it is.
func relief(_ p: Pic, _ wall: Pic?, _ hex: Int, _ core: [Int], _ gain: Float = 0) -> Pic {
    let g = rgb(hex), ground = wall.map { seen($0, p.w, p.h) } ?? bare(p); var o = p
    for y in 0..<p.h { for x in 0..<p.w {
        let i = (y * p.w + x) * 4; var a = core.count >= 4 ? inside(x, y, core) : 0, k = g / simd_max(ground(x, y), SIMD3(repeating: 0.004)); if gain > 0 { k += a * (SIMD3(repeating: gain) - k) }; let shown = SIMD3(p.p[i], p.p[i + 1], p.p[i + 2]) * k
        for k in 0..<3 { a = max(a, shown[k] > g[k] ? (shown[k] - g[k]) / max(1 - g[k], 0.02) : (g[k] - shown[k]) / max(g[k], 0.02)) }
        a = min(a, 1); if a < 0.07 { let q = max(a - 0.018, 0) / 0.052; a = 0.07 * q * q * (3 - 2 * q) }; let f = shown - (1 - a) * g; for k in 0..<3 { o.p[i + k] = a == 0 ? 0 : min(max(f[k], 0), a) }; o.p[i + 3] = a
    } }
    return o
}
/// What has to be laid over a colour to change it into another: how opaque it has to be, and the colour itself with that already taken in.
func cover(_ shown: SIMD3<Float>, _ g: SIMD3<Float>) -> SIMD4<Float> {
    var a: Float = 0; for k in 0..<3 { a = max(a, shown[k] > g[k] ? (shown[k] - g[k]) / max(1 - g[k], 0.02) : (g[k] - shown[k]) / max(g[k], 0.02)) }; a = min(a, 1)
    let f = simd_clamp(shown - (1 - a) * g, SIMD3(repeating: 0), SIMD3(repeating: a)); return SIMD4(f, a)
}
func coat(_ p: Pic, _ hex: Int, _ gain: Float) -> Pic {
    let g = rgb(hex), n = p.w * p.h, lum = (0..<n).map { 0.2126 * p.p[$0 * 4] + 0.7152 * p.p[$0 * 4 + 1] + 0.0722 * p.p[$0 * 4 + 2] }, mean = lum.reduce(0, +) / Float(n), most = 2.4 * (lum.reduce(0) { $0 + ($1 / mean - 1) * ($1 / mean - 1) } / Float(n)).squareRoot(); var o = p, dice = SystemRandomNumberGenerator()
    for i in 0..<n {
        let q = cover(g * (1 + gain * min(max(lum[i] / mean - 1, -most), most)), g), r = Float.random(in: -0.5..<0.5, using: &dice) / 255      // so faint that every step counts: rounded by chance, not all at the same place
        let a = max(0, ((q.w + r) * 255).rounded()) / 255, f = q.w > 0 ? a / q.w : 0; for k in 0..<3 { o.p[i * 4 + k] = min(q[k] * f, a) }; o.p[i * 4 + 3] = a
    }
    return o
}
func edge(_ p: Pic, _ wall: Pic, _ plate: Pic, _ g: SIMD3<Float>, _ h: SIMD3<Float>, _ left: Bool) -> Pic {
    var o = Pic(w: p.w, h: 1, p: [Float](repeating: 0, count: p.w * 4)); let bw = seen(wall, p.w, p.h), bp = seen(plate, p.w, p.h)
    for x in 0..<p.w {
        let on = left ? x < p.w / 2 : x >= p.w / 2, c = on ? h : g; var sum = SIMD3<Float>(); for y in 0..<p.h { let i = (y * p.w + x) * 4; sum += SIMD3(p.p[i], p.p[i + 1], p.p[i + 2]) / simd_max(on ? bp(x, y) : bw(x, y), SIMD3(repeating: 0.004)) }
        let far = abs(Float(x) + 0.5 - Float(p.w) / 2) / (Float(p.w) / 2), k = min(max((1 - far) / 0.4, 0), 1), q = cover(c * (1 + (sum / Float(p.h) - 1) * k * k * (3 - 2 * k)), c); for j in 0..<4 { o.p[x * 4 + j] = q[j] }
    }
    return o
}
func make(_ spec: String) -> Pic {
    var s = spec, part: [Int] = [], ends: [Int] = []; if let k = s.lastIndex(of: "~") { ends = s[s.index(after: k)...].split(separator: ",").compactMap { Int($0) }; s = String(s[..<k]) }; if let k = s.lastIndex(of: "/"), case let f = s[s.index(after: k)...].split(separator: ","), case let n = f.compactMap({ Int($0) }), n.count == 4, f.count == 4 { part = n; s = String(s[..<k]) }
    var o: Pic
    if s.hasPrefix("matte") || s.hasPrefix("over") || s.hasPrefix("relief"), let c = s.firstIndex(of: ":") {
        let halves = s[s.index(after: c)...].split(separator: "!"), core = halves.count > 1 ? halves[1].split(separator: ",").compactMap { Int($0) } : [], q = halves[0].split(separator: "@"), f = q[0].split(separator: ",").map(String.init), ends = (q.last ?? "").split(separator: "="), r = ends.compactMap { Int($0.split(separator: "*").first ?? "", radix: 16) }, evens = (ends.last ?? "").split(separator: "*").dropFirst().compactMap { Float($0) }, calm = evens.first ?? 0, star = s[..<c].split(separator: "*").dropFirst().compactMap { Float($0) }, edge = star.first ?? 0; guard q.count == 2, f.count == (s.hasPrefix("over") ? 4 : s.hasPrefix("relief") ? 1 : 2), let g = r.first else { fail("cannot make sense of \(spec)") }
        func part(_ f: [String]) -> Pic {
            let b = zip(f, ["0", "1"]).map { $0.0.replacingOccurrences(of: "-\($0.1).png", with: "-g\($0.1).png") }.filter { FileManager.default.fileExists(atPath: $0) }
            var o = matte(load(f[0]), load(f[1]), g, b.count == 2 ? b.map(load) : [], f.count == 2 && s.hasPrefix("matte") && star.count > 1 ? star[1] : 0); if edge > 0 { fade(&o, edge) }; return o
        }
        if s.hasPrefix("relief") { let w = f[0].replacingOccurrences(of: "-0.png", with: "-g0.png"); o = relief(load(f[0]), FileManager.default.fileExists(atPath: w) ? load(w) : nil, g, core, star.count > 1 ? star[1] : 0); if edge > 0 { fade(&o, edge) } } else { o = part(Array(f[0..<2])) }; if f.count == 4 { o = over(o, part(Array(f[2...])), g, star.count > 1 ? star[1] : 1, core) }; if r.count > 1 { level(&o, r[1], core, calm, evens.count > 1 ? evens[1] : 0.65) }
    }
    else if s.hasPrefix("coat") || s.hasPrefix("edge"), let c = s.firstIndex(of: ":") {
        let k = Float(s[..<c].split(separator: "*").dropFirst().first ?? "1") ?? 1, q = s[s.index(after: c)...].split(separator: "@"), r = q[1].split(separator: "=").compactMap { Int($0, radix: 16) }, f = String(q[0])
        func beside(_ x: String) -> Pic { load(f.replacingOccurrences(of: "-0.png", with: x)) }
        o = s.hasPrefix("coat") ? coat(load(f), r[0], k) : edge(load(f), beside("-g0.png"), beside("-h0.png"), rgb(r[0]), rgb(r[1]), k > 0)
    }
    else if s.hasPrefix("screen"), let c = s.firstIndex(of: ":") {
        let k0 = Float(s[..<c].split(separator: "*").dropFirst().first ?? "1") ?? 1; o = load(String(s[s.index(after: c)...]))
        for k in 0..<o.w * o.h { for j in 0..<3 { o.p[k * 4 + j] *= k0 }; let m = max(o.p[k * 4], o.p[k * 4 + 1], o.p[k * 4 + 2]); if m < 0.008 { for j in 0..<4 { o.p[k * 4 + j] = 0 } } else { o.p[k * 4 + 3] = m } }
    }
    else if s.hasPrefix("soft"), let c = s.firstIndex(of: ":") {
        let q = s[..<c].split(separator: "*").dropFirst().compactMap { Float($0) }, deep = q.count > 1 ? q[1] : 1; o = load(String(s[s.index(after: c)...])); let e = max(1, (q.first ?? 0.05) * Float(min(o.w, o.h)))
        for y in 0..<o.h { for x in 0..<o.w {
            let i = (y * o.w + x) * 4, d = min(1, Float(min(x, y, o.w - 1 - x, o.h - 1 - y)) / e), k = d * d * (3 - 2 * d); let a = o.p[i + 3]
            if deep != 1, a > 0, a < 1 { let m = max(o.p[i], o.p[i + 1], o.p[i + 2]) / a, w = max(0, 1 - m * 5); o.p[i + 3] = a + w * (1 - pow(1 - a, deep) - a) }
            for j in 0..<4 { o.p[i + j] *= k }; if o.p[i + 3] < 0.008 { for j in 0..<4 { o.p[i + j] = 0 } }
        } }
    }
    else if s.hasPrefix("seam") {
        let c = s.firstIndex(of: ":")!, force = s[..<c].split(separator: "*").dropFirst().compactMap { Float($0) }, q = s[s.index(after: c)...].split(separator: "!"), f = q[0].split(separator: ",").map { load(String($0)) }, r = q[1].split(separator: ",").compactMap { Float($0) }; guard f.count == 3, r.count == 2 else { fail("cannot read \(s)") }; o = f[0]
        func lum(_ p: Pic, _ i: Int) -> Float { 0.299 * p.p[i] + 0.587 * p.p[i + 1] + 0.114 * p.p[i + 2] }
        for y in 0..<o.h { let a = min(max((Float(y) + 0.5 - r[0]) / (r[1] - r[0]), 0), 1); for x in 0..<o.w {
            let i = (y * o.w + x) * 4, was = lum(f[1], i) * (1 - a) + lum(f[2], i) * a, now = lum(f[0], i), lit = now > was, need = lit ? (now - was) / max(1 - was, 0.05) : (was - now) / max(was, 0.05), t = min(max(need - 0.012, 0) * 1.03, 1) * (force.count == 2 ? force[1] + (force[0] - force[1]) * a : 1)
            for k in 0..<3 { o.p[i + k] = lit ? t : 0 }; o.p[i + 3] = t
        } }
    }
    else { o = load(s) }
    if part.count == 4 { var c = Pic(w: part[2], h: part[3], p: []); for y in 0..<c.h { let a = ((y + part[1]) * o.w + part[0]) * 4; c.p += o.p[a..<a + c.w * 4] }; o = c }
    if ends.count == 2 { for y in 0..<o.h { let k = min(1, min((Float(y) + 0.5) / Float(max(ends[0], 1)), (Float(o.h - y) - 0.5) / Float(max(ends[1], 1)))); if k < 1 { for i in y * o.w * 4..<(y + 1) * o.w * 4 { o.p[i] *= k } } } }
    return o
}

var a = Array(CommandLine.arguments.dropFirst()), png: String?
if let k = a.firstIndex(of: "--png") { png = a[k + 1]; a.removeSubrange(k...k + 1); try? FileManager.default.createDirectory(atPath: png!, withIntermediateDirectories: true) }
guard a.count > 1 else { fail("pack <out.parts> <pictures...>") }
// "ERP1", how many, then for each its width, height, place and length, then the pictures, each squeezed with LZFSE
var body = Data(), list: [UInt32] = [], raw = 0; let start = 8 + (a.count - 1) * 16
for (n, f) in a[1...].enumerated() {
    let i = image(make(f)), size = i.width * i.height * 4; var b = [UInt8](repeating: 0, count: size), z = [UInt8](repeating: 0, count: size + 65536)
    let c = CGContext(data: &b, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!; c.setBlendMode(.copy); c.interpolationQuality = .none; c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
    let got = compression_encode_buffer(&z, z.count, b, size, nil, COMPRESSION_LZFSE); guard got > 0 else { fail("could not squeeze \(f)") }
    list += [UInt32(i.width), UInt32(i.height), UInt32(start + body.count), UInt32(got)]; body.append(contentsOf: z[0..<got]); raw += size
    if let p = png { try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: p + String(format: "/%02d.png", n))) }
}
var out = Data("ERP1".utf8); for v in [UInt32(a.count - 1)] + list { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }; out.append(body)
do { try out.write(to: URL(fileURLWithPath: a[0])) } catch { fail("could not write \(a[0])") }
print("\((a[0] as NSString).lastPathComponent): \(a.count - 1) pictures, \(out.count / 1000) KB, \(raw / 1000) KB unpacked")
