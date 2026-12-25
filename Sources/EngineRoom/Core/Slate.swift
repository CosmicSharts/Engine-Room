//  Slate.swift
//  The picture behind a view, drawn by the processor straight into memory that the window server reads.
//
//  Left to itself macOS draws the larger views on the GPU. That holds some 90 MB, and the drawing has to wait
//  its turn whenever something else keeps the GPU busy, which is just when a monitor is wanted.

import AppKit
import IOSurface

final class Slate {
    /// When drawing screens to files the pictures have to be ordinary images.
    static var asImages = false
    static var lends = !CommandLine.arguments.contains("--keep")
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!, tag = space.copyPropertyList()
    private static var resting: [Slate] = [], waking = false
    /// True while somebody pulls at the window, when every view has another size at every step. New memory for each would cost more than
    /// the drawing itself, so for that time it is taken with room to spare, and the layer shows the part in use.
    static var hurry = false
    private final class Face {
        let memory: IOSurface; private(set) var lent = false; var fresh = true
        init(_ m: IOSurface) { memory = m }
        /// Lent memory is macOS's to take if it runs short, and does not count as in use.
        func lend(_ on: Bool) { if on != lent { memory.setPurgeable(IOSurfacePurgeabilityState(rawValue: on ? 1 : 0), oldState: nil); lent = on } }
    }
    private var faces: [Face] = [], front: Face?, wide = 0, high = 0, roomW = 0, roomH = 0, cleared = true, tries = 0

    /// Set by whoever paints every pixel itself, clear ones too. Then nothing is wiped before.
    var whole = false
    /// `paint` answers whether it covered every pixel, which saves clearing first and blending afterwards.
    func show(in layer: CALayer?, _ size: CGSize, scale: CGFloat, _ paint: (CGContext) -> Bool) {
        guard let layer else { return }
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard w > 0, h > 0, w <= 16384, h <= 16384 else { drop(layer); return }
        if w != wide || h != high || (!Slate.hurry && (w != roomW || h != roomH)) {
            if !Slate.hurry || Slate.asImages { faces = []; front = nil; roomW = w; roomH = h }
            else if faces.isEmpty || w > roomW || h > roomH { faces = []; front = nil; if w > roomW { roomW = (w + 319) / 64 * 64 }; if h > roomH { roomH = h == high || high == 0 ? h : (h + 191) / 64 * 64 } }
            wide = w; high = h
        }
        guard let face = spare() else { return }
        let m = face.memory; m.lock(options: [], seed: nil); defer { m.unlock(options: [], seed: nil) }
        guard let c = CGContext(data: m.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: m.bytesPerRow, space: Slate.space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: scale, y: -scale); c.textMatrix = CGAffineTransform(scaleX: 1, y: -1); c.setShouldSmoothFonts(false)
        let all = CGRect(origin: .zero, size: CGSize(width: size.width + 1, height: size.height + 1))
        func once() -> Bool { c.saveGState(); defer { c.restoreGState() }; return paint(c) }
        if cleared && !whole && !face.fresh { c.clear(all) }; face.fresh = false
        let solid = once(); if !solid && !cleared && !whole { c.clear(all); _ = once() }
        cleared = !solid; layer.contentsScale = scale; layer.isOpaque = solid; layer.contents = Slate.asImages ? c.makeImage() as Any? : m; front = face
        let part = w == roomW && h == roomH ? CGRect(x: 0, y: 0, width: 1, height: 1) : CGRect(x: 0, y: layer.contentsAreFlipped() ? 0 : 1 - CGFloat(h) / CGFloat(roomH), width: CGFloat(w) / CGFloat(roomW), height: CGFloat(h) / CGFloat(roomH)); if layer.contentsRect != part { layer.contentsRect = part }
        if faces.count > 1, Slate.lends { if tries == 0 { Slate.resting.append(self) }; tries = 4; Slate.wake() }
    }
    /// A picture that never changes, in the same kind of memory, so that there is one copy of it however many layers show it.
    static func memory(_ i: CGImage) -> Any? { picture(i.width, i.height) { $0.setBlendMode(.copy); $0.interpolationQuality = .none; $0.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)) } }
    static func picture(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> Any? {
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue; guard w > 0, h > 0 else { return nil }
        if asImages { guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }; draw(c); return c.makeImage() }
        guard let m = IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA]) else { return nil }
        if let t = tag { IOSurfaceSetValue(unsafeBitCast(m, to: IOSurfaceRef.self), kIOSurfaceColorSpace, t) }
        m.lock(options: [], seed: nil); defer { m.unlock(options: [], seed: nil) }
        guard let c = CGContext(data: m.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: m.bytesPerRow, space: space, bitmapInfo: info) else { return nil }; draw(c); return m
    }
    /// Gives all of the memory back, for a view that cannot be seen. It has to be drawn again before it is shown. The window server can hold
    /// on to a picture for as long as the window stays closed, so what it still has is marked as macOS's to take.
    func drop(_ layer: CALayer?) { if front == nil && faces.isEmpty { return }; layer?.contents = nil; if !Slate.asImages { faces.forEach { $0.lend(true) } }; faces = []; front = nil }

    /// Memory that is neither on screen now nor still being read by the window server.
    private func spare() -> Face? {
        let free = faces.filter { $0 !== front && !$0.memory.isInUse }
        if let f = free.first {
            if faces.count > 2, free.count > 1, let extra = free.last { faces.removeAll { $0 === extra } }
            f.lend(false); return f
        }
        if faces.count >= 4 { return faces.first { $0 !== front } }
        guard let m = IOSurface(properties: [.width: roomW, .height: roomH, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA]) else { return nil }
        if let t = Slate.tag { IOSurfaceSetValue(unsafeBitCast(m, to: IOSurfaceRef.self), kIOSurfaceColorSpace, t) }
        let f = Face(m); faces.append(f); return f
    }
    /// Once the window server has let go of the picture before this one, macOS may have its memory until it is needed again.
    private static func wake() {
        if waking { return }; waking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            waking = false; let l = resting; resting = []
            for s in l {
                s.tries -= 1; var busy = false
                for f in s.faces where f !== s.front && !f.lent { if f.memory.isInUse { busy = true } else { f.lend(true) } }
                if busy && s.tries > 0 { resting.append(s) } else { s.tries = 0 }
            }
            if !resting.isEmpty { wake() }
        }
    }
}

/// A view whose picture can be let go while nobody can see it.
protocol Pictured: NSView { func dropPicture() }

extension NSView {
    func dropPictures() { (self as? Pictured)?.dropPicture(); subviews.forEach { $0.dropPictures() } }
}
