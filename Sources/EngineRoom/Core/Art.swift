//  Art.swift
//  The photo-real parts. Each was modelled in Art/ and path-traced once, by day and by night light.
//  The app only assembles them, so the finest picture costs no more than a flat one.

import AppKit
import Compression

enum Art {
    /// Inside the app, or wherever ER_ART points while it is being worked on.
    private static let folder: URL? = ProcessInfo.processInfo.environment["ER_ART"].map { URL(fileURLWithPath: $0) } ?? Bundle.main.resourceURL?.appendingPathComponent("Art")
    /// A set of pictures as Art/pack.swift writes it: "ERP1", how many, then for each its width, height, place and length, then the
    /// pictures themselves, unchanged but for LZFSE. Nothing in it waits for the video hardware, which is busy just when a monitor is wanted.
    private final class Pack {
        let data: Data; private(set) var at: [(w: Int, h: Int, from: Int, length: Int)] = []
        init?(_ u: URL) {
            guard let d = try? Data(contentsOf: u, options: Art.near ? .alwaysMapped : []), d.count > 8, d.prefix(4).elementsEqual("ERP1".utf8) else { return nil }; data = d
            func word(_ i: Int) -> Int { 4 + i * 4 + 4 <= d.count ? (0..<4).reduce(0) { $0 | Int(d[d.startIndex + 4 + i * 4 + $1]) << ($1 * 8) } : 0 }
            for i in 0..<min(word(0), 500) { let q = (w: word(1 + i * 4), h: word(2 + i * 4), from: word(3 + i * 4), length: word(4 + i * 4)); if q.w < 1 || q.h < 1 || q.w > 8192 || q.h > 8192 || q.from + q.length > d.count { return nil }; at.append(q) }
            if at.isEmpty { return nil }
        }
        func image(_ i: Int) -> CGImage? {
            guard at.indices.contains(i), case let q = at[i], case let n = q.w * q.h * 4, let m = malloc(n) else { return nil }
            let got = data.withUnsafeBytes { compression_decode_buffer(m.assumingMemoryBound(to: UInt8.self), n, $0.baseAddress!.assumingMemoryBound(to: UInt8.self) + q.from, q.length, nil, COMPRESSION_LZFSE) }
            guard got == n, let p = CGDataProvider(dataInfo: nil, data: m, size: n, releaseData: { _, d, _ in free(UnsafeMutableRawPointer(mutating: d)) }) else { free(m); return nil }
            return CGImage(width: q.w, height: q.h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: q.w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }
    private static var open: [String: Pack] = [:]
    /// On the Mac's own disk the files need not be read into memory. Anywhere else they are: a disk that goes away would take the app with it.
    private static let near: Bool = { let v = try? folder?.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey]); return v?.volumeIsLocal == true && v?.volumeIsInternal == true }()
    /// Gives back everything that can be made again, once nobody can see any of it.
    static func rest() { open = [:]; sized = [:]; Panel.forget(); Plant.forget(); Counter.forget(); Ink.forget(); Paragraph.forget(); Glyph.forget(); malloc_zone_pressure_relief(nil, 0) }
    private static func source(_ name: String) -> Pack? {
        if let s = open[name] { return s }; let look = P.dark && name != "icon" ? "-night" : "-day"                                    // the icon is the same by day and by night
        guard let s = folder.flatMap({ Pack($0.appendingPathComponent(name + look + ".parts")) }) else { return nil }; open[name] = s; return s
    }
    /// Called when the look changes from day to night.
    static func turn() { open = [:]; sized = [:] }
    static func has(_ name: String) -> Bool { source(name) != nil }
    /// One picture out of a set, unpacked straight away.
    static func image(_ name: String, _ i: Int = 0) -> CGImage? { Stopwatch.cost("unpacking") { source(name)?.image(i) } }

    typealias Edges = (left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat)
    /// How a part was pictured, in units of 100 points: the whole picture, the part itself in the middle of it, and how far in from
    /// each edge of the picture nothing may be stretched (0: all of it may).
    struct Shape {
        let w: CGFloat, h: CGFloat, bw: CGFloat, bh: CGFloat, keep: Edges
        init(_ w: CGFloat, _ h: CGFloat, _ bw: CGFloat, _ bh: CGFloat, _ keep: Edges = (0, 0, 0, 0)) { self.w = w; self.h = h; self.bw = bw; self.bh = bh; self.keep = keep }
        /// Where the picture has to go so that the part itself covers `r`. k: how large the part is made, 1 being the size it was pictured for.
        func around(_ r: CGRect, _ k: CGFloat = 1) -> CGRect { r.insetBy(dx: -(w - bw) * 50 * k, dy: -(h - bh) * 50 * k) }
    }
    /// A part whose picture is to cover `size` points, cut so that its ends and corners keep their shape while the middle stretches.
    static func stretch(_ src: CGImage, _ s: Shape, _ size: CGSize, _ k: CGFloat, scale: CGFloat) -> CGImage? { sheet(src, s, size, k, scale: scale)?.makeImage() }
    static func sheet(_ src: CGImage, _ s: Shape, _ size: CGSize, _ k: CGFloat, scale: CGFloat) -> CGContext? {
        let W = Int((size.width * scale).rounded()), H = Int((size.height * scale).rounded())
        guard W > 0, H > 0, let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let px = CGFloat(src.width) / s.w, unit = 100 * k * scale
        /// Cuts along one side, in pixels of the picture and of the result.
        func cuts(_ a: CGFloat, _ b: CGFloat, _ from: Int, _ to: Int) -> [(CGFloat, CGFloat, Int, Int)] {
            if a == 0 && b == 0 { return [(0, CGFloat(from), 0, to)] }
            var l = Int((a * unit).rounded()), r = Int((b * unit).rounded()); if l + r > to { let f = Double(to) / Double(l + r); l = Int(Double(l) * f); r = to - l }
            let u = (a * px).rounded(), v = (b * px).rounded(); return [(0, u, 0, l), (u, CGFloat(from) - u - v, l, to - l - r), (CGFloat(from) - v, v, to - r, r)].filter { $0.1 > 0 && $0.3 > 0 }
        }
        c.interpolationQuality = .high; c.setShouldAntialias(false); c.setBlendMode(.copy)
        for (sx, sw, dx, dw) in cuts(s.keep.left, s.keep.right, src.width, W) { for (sy, sh, dy, dh) in cuts(s.keep.top, s.keep.bottom, src.height, H) {
            if let part = src.cropping(to: CGRect(x: sx, y: sy, width: sw, height: sh)) { c.draw(part, in: CGRect(x: dx, y: H - dy - dh, width: dw, height: dh)) }
        } }
        return c
    }

    static var held: Int { sized.values.reduce(0) { $0 + $1.bytesPerRow * $1.height } }
    private static var sized: [String: CGImage] = [:]
    /// The same at exactly the pixels it will cover, so that nothing is resampled again on the way to the screen.
    static func image(_ name: String, _ i: Int = 0, _ size: CGSize, scale: CGFloat, keep: Bool = false) -> CGImage? {
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded()), key = "\(name) \(i) \(w) \(h)"; if let s = sized[key] { return s }
        guard w > 0, h > 0, let p = image(name, i), let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.interpolationQuality = .high; c.draw(p, in: CGRect(x: 0, y: 0, width: w, height: h)); let out = c.makeImage(); if keep { sized[key] = out }; return out
    }
}
