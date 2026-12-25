//  Jar.swift
//  The four liquids in the battery jar, put together row by row from pictures of the jar full of each of them.
//  They stand on one another and the eye is a little above them, so at each border the lower one is seen through
//  the upper one, and fades into it from the front of the jar to the back.

import AppKit
import EngineC

final class Jar {
    let layer = CALayer()
    /// Half of what can be seen of a border, from the front of the jar to the back, and half the height of the pictures of one, in points.
    private static let deep: CGFloat = 4.42, reach: CGFloat = 9
    private var bodies: [CGContext] = [], cap: CGContext?, seam: CGContext?, slate = Slate(), size = CGSize.zero, scale: CGFloat = 2, roof = 0, high = 0
    private var at: [CGFloat] = [], from: [CGFloat] = [], goal: [CGFloat] = [], begun: CFTimeInterval = 0, beat: CFTimeInterval = 0, link: CADisplayLink?, drawn: [Int] = []
    var ready: Bool { bodies.count == 4 }

    init() { slate.whole = true; layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull()] }

    /// Makes the pictures for a jar of this size. picture: where the whole picture of the jar lies, roof: where the lid ends, both seen from the jar's own corner.
    func dress(_ size: CGSize, picture: CGRect, roof: CGFloat, outline: CGPath, scale: CGFloat) {
        let parts: [Plant.Part] = [.wired, .apps, .compressed, .cached], cut = CGRect(origin: CGPoint(x: -picture.minX, y: -picture.minY), size: size)
        if self.size.height > 1, self.size != size { let k = size.height / self.size.height; at = at.map { $0 * k }; from = from.map { $0 * k }; goal = goal.map { $0 * k } }
        self.size = size; self.scale = scale; self.roof = Int((roof * scale).rounded()); drawn = []
        bodies = parts.compactMap { Plant.sheet($0, picture.size, cut: cut, outline: outline, scale: scale) }; high = bodies.first?.height ?? 0
        func strip(_ p: Plant.Part) -> CGContext? { Plant.sheet(p, CGSize(width: picture.width, height: Jar.reach * 2), cut: CGRect(x: cut.minX, y: 0, width: size.width, height: Jar.reach * 2), outline: nil, scale: scale) }
        cap = strip(.cap); seam = strip(.seam); if !at.isEmpty { draw() }
    }
    /// While the window is being pulled the layer only stretches, and heights in it have to be those of the pictures it still holds.
    private var pull: CGFloat { size.height > 1 && layer.bounds.height > 1 ? size.height / layer.bounds.height : 1 }
    func drop() { link?.invalidate(); link = nil; bodies = []; cap = nil; seam = nil; drawn = []; slate.drop(layer); layer.contents = nil }

    /// Where the four of them end, from the lowest up, in points from the top of the jar. What moves by less than three points, as they do at
    /// nearly every look, is shown at once; anything larger flows.
    func set(_ tops: [CGFloat], from view: NSView?) {
        let k = pull, tops = tops.map { $0 * k }; if at.count != tops.count { at = tops }; goal = tops
        guard ready else { at = tops; return }
        // The screen's clock stands still for a window that is not being shown. A flow it has let down is finished here, so that no level is ever left behind.
        let now = CACurrentMediaTime(); if let l = link, now - max(begun, beat) > 0.3 { l.invalidate(); link = nil; at = tops; draw(); return }
        if let v = view, v.window != nil, v.window!.isVisible, v.window!.occlusionState.contains(.visible), zip(at, tops).contains(where: { abs($0 - $1) > 3 }) {
            from = at; begun = CACurrentMediaTime(); if link == nil { let l = v.displayLink(target: self, selector: #selector(step)); l.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 40, preferred: 30); l.add(to: .main, forMode: .common); link = l }
        } else if link == nil { at = tops; draw() } else { from = at; begun = CACurrentMediaTime() }
    }
    @objc private func step(_ l: CADisplayLink) {
        beat = CACurrentMediaTime()
        let t = min(1, (CACurrentMediaTime() - begun) / 0.45), k = CGFloat(1 - pow(1 - t, 3)); at = zip(from, goal).map { $0 + ($1 - $0) * k }; if t >= 1 { at = goal; l.invalidate(); link = nil }; draw()
    }

    /// How much of each liquid, and of the surface on top, a row shows, in 256ths.
    private func shares(_ y: Int, _ t: [Int]) -> [Int] {
        let d = Jar.deep * scale, r = Jar.reach * scale; func below(_ i: Int) -> Int { Int((min(max((CGFloat(y - t[i]) + 0.5 + d) / (2 * d), 0), 1) * 256).rounded()) }
        let a = [below(0), below(1), below(2)], up = CGFloat(y - t[3]) + 0.5, top = up < -r ? 0 : up < d + 2 ? 256 : Int((max(0, 1 - (up - d - 2) / (r - d - 2)) * 256).rounded()), rest = up < d + 2 ? 0 : 256 - top
        let w = [a[0], a[1] - a[0], a[2] - a[1], 256 - a[2]].map { max(0, $0) * rest / 256 }; return w + [top]
    }
    private func draw() {
        let t = at.map { Int(($0 * scale).rounded()) }; guard ready, t.count == 4, t != drawn else { return }; drawn = t
        let w = bodies[0].width * 4, r = Int((Jar.reach * scale).rounded()), pictures = bodies.map { $0.data!.assumingMemoryBound(to: UInt8.self) }, row = bodies.map(\.bytesPerRow)
        let lid = cap.map { $0.data!.assumingMemoryBound(to: UInt8.self) }, line = seam.map { $0.data!.assumingMemoryBound(to: UInt8.self) }
        Stopwatch.cost("liquids") { slate.show(in: layer, size, scale: scale) { c in
            guard let m = c.data?.assumingMemoryBound(to: UInt8.self), c.width * 4 == w else { return false }
            let first = max(roof, t[3] - r, 0), last = max(min(high, c.height), first); memset(m, 0, min(first, c.height) * c.bytesPerRow); if last < c.height { memset(m + last * c.bytesPerRow, 0, (c.height - last) * c.bytesPerRow) }
            for y in first..<last {
                // Away from every border there is one liquid and nothing else
                if y > t[3] + r, !t.contains(where: { abs(y - $0) <= r + 1 }) { let i = y >= t[0] ? 0 : y >= t[1] ? 1 : y >= t[2] ? 2 : 3; memcpy(m + y * c.bytesPerRow, pictures[i] + y * row[i], w); continue }
                var rows: [UnsafePointer<UInt8>?] = [], share: [UInt16] = []
                for (i, s) in shares(y, t).enumerated() where s > 0 { if i < 4 { rows.append(UnsafePointer(pictures[i] + y * row[i])); share.append(UInt16(s)) } else if let l = lid, let k = cap, case let q = y - t[3] + r, q >= 0, q < k.height { rows.append(UnsafePointer(l + q * k.bytesPerRow)); share.append(UInt16(s)) } }
                let out = m + y * c.bytesPerRow; if rows.isEmpty { memset(out, 0, w); continue }; er_mix_row(out, &rows, &share, Int32(rows.count), w)
                // The fine line where a border meets the glass, for each liquid that is there and has another above it
                if let l = line, let k = seam { for i in 0..<3 where (i == 0 ? high : t[i - 1]) > t[i] && t[i] > t[3] { let q = y - t[i] + r; if q >= 0, q < k.height { er_lay_row(out, l + q * k.bytesPerRow, w) } } }
            }
            return false
        } }
    }
    /// How light the liquid is at one height, to choose the colour of lettering on top of it.
    func tone(_ y: CGFloat, over ground: CGColor) -> CGFloat {
        let t = goal.map { Int(($0 * scale).rounded()) }, n = min(max(Int(y * pull * scale), 0), max(high - 1, 0)); guard ready, t.count == 4, let g = ground.components, g.count >= 3 else { return 0 }
        var sum = [CGFloat](repeating: 0, count: 4); let w = bodies[0].width
        for (i, s) in shares(n, t).prefix(4).enumerated() where s > 0 { let q = bodies[i].data!.assumingMemoryBound(to: UInt8.self) + n * bodies[i].bytesPerRow; for x in stride(from: w * 3 / 8, to: w * 5 / 8, by: 3) { for j in 0..<4 { sum[j] += CGFloat(q[x * 4 + j]) * CGFloat(s) } } }
        let k = CGFloat(stride(from: w * 3 / 8, to: w * 5 / 8, by: 3).underestimatedCount) * 255 * 256, a = sum[3] / k; func c(_ j: Int, _ i: Int) -> CGFloat { sum[j] / k + (1 - a) * g[i] }; return 0.299 * c(2, 0) + 0.587 * c(1, 1) + 0.114 * c(0, 2)
    }
}
