//  Icons.swift
//  App icons, fetched in the background and kept as small bitmaps.

import AppKit
import UniformTypeIdentifiers

final class Icons {
    static let shared = Icons()
    private let queue = DispatchQueue(label: "engine.icons", qos: .utility)
    private var made: [String: CGImage] = [:], asked = Set<String>()                    // a "+" in front marks the large ones
    var onLoad: (() -> Void)?
    private var pending = false

    func image(_ bundle: String, _ size: CGFloat) -> CGImage? {
        let big = size > 20, key = big ? "+" + bundle : bundle
        if let i = made[key] { return i }
        if asked.insert(key).inserted {
            queue.async { [self] in
                let i = Icons.bitmap(Guarded.contains(bundle) ? Guarded.app(bundle)?.icon ?? NSWorkspace.shared.icon(for: .applicationBundle) : NSWorkspace.shared.icon(forFile: bundle), big ? 128 : 36)
                DispatchQueue.main.async { [self] in
                    made[key] = i
                    if !pending { pending = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in pending = false; onLoad?() } }
                }
            }
        }
        return big ? made[bundle] : nil                                  // the small one will do until the large one is ready
    }
    /// Waits for everything asked for so far. Used when drawing screens to files.
    func settle() { queue.sync {} }

    private static func bitmap(_ icon: NSImage, _ px: Int) -> CGImage? {
        guard let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        var r = CGRect(x: 0, y: 0, width: px, height: px)
        guard let g = icon.cgImage(forProposedRect: &r, context: NSGraphicsContext(cgContext: c, flipped: false), hints: nil) else { return nil }
        c.interpolationQuality = .high; c.draw(g, in: CGRect(x: 0, y: 0, width: px, height: px)); return c.makeImage()
    }
}

extension CGContext {
    /// An image the right way up in a flipped view.
    func image(_ i: CGImage, in r: CGRect) {
        saveGState(); interpolationQuality = .high
        translateBy(x: r.minX, y: r.maxY); scaleBy(x: 1, y: -1)
        draw(i, in: CGRect(x: 0, y: 0, width: r.width, height: r.height)); restoreGState()
    }
    func icon(bundle: String, glyph: String, in r: CGRect, ink: CGColor) {
        if !bundle.isEmpty {
            if let i = Icons.shared.image(bundle, r.width) { image(i, in: r) }
            else { fill(r.insetBy(dx: 1, dy: 1), radius: r.width * 0.22, P.rule) }
            return
        }
        Glyph.draw(self, glyph == "app" ? "app" : glyph, center: CGPoint(x: r.midX, y: r.midY), size: r.width * 0.74, ink)
    }
    func icon(_ e: Entity, in r: CGRect, ink: CGColor) { icon(bundle: e.bundle, glyph: e.glyph, in: r, ink: ink) }
}
