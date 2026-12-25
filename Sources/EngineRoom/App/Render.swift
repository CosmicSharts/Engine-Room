//  Render.swift
//  Draws every screen to picture files without opening a window. Used to check the layout.
//  EngineRoom --render <folder> [--seconds 6] [--pace 0.5] [--size 1280x830] [--only overview,cpu] [--look light,dark] [--history <file> [--record]]
//  EngineRoom --bench <seconds> [--only overview,cpu,resize] [--layers] [--regions]: what each page costs to keep on screen, and what holds its memory.

import AppKit

final class Renderer {
    private let args = CommandLine.arguments
    private func option(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    private lazy var folder = URL(fileURLWithPath: option("--render") ?? ".")
    private let shell = Shell(); private var window: NSWindow!

    static func display(_ l: CALayer) { l.layoutIfNeeded(); l.displayIfNeeded(); l.sublayers?.forEach(display) }
    private static func layOut(_ v: NSView) { v.needsLayout = true; v.subviews.forEach(layOut) }
    static func save(_ v: NSView, _ url: URL, scale: CGFloat = 2) {
        layOut(v); v.layoutSubtreeIfNeeded(); v.redrawTree(); v.displayIfNeeded(); CATransaction.flush(); guard let l = v.layer else { return }; display(l)
        let w = Int(v.bounds.width * scale), h = Int(v.bounds.height * scale); guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(P.ground); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); if l.contentsAreFlipped() { c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: scale, y: -scale) } else { c.scaleBy(x: scale, y: scale) }
        l.render(in: c); if let i = c.makeImage() { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: url) }
    }
    func run() {
        Settings.scratch = [:]; Slate.asImages = option("--bench") == nil; KeyTable.posing = Slate.asImages; try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = (option("--size") ?? "1280x830").split(separator: "x").compactMap { Double($0) }; window = AppDelegate.makeWindow(shell, size: CGSize(width: size[0], height: size[1])); AppControl.shared.shell = shell
        if let h = option("--history") { Archive.shared.open(h) }
        if args.contains("--record") { AppControl.shared.onTick = [{ Archive.shared.add(Store.shared) }] }      // real minutes, for a picture of the history page
        if let b = option("--bench").flatMap(Double.init) { bench(b); return }
        if let t = option("--tape") {
            shell.open(.overview); for k in Tape.load(t) { AppControl.shared.received(k) }; AppControl.shared.windowVisible = true
            Timer.scheduledTimer(withTimeInterval: 0.05, repeats: false) { _ in self.shoot() }; return
        }
        if option("--keep-tape") != nil { AppControl.shared.onTape = { Tape.kept.append($0) } }
        shell.open(.overview); AppControl.shared.windowVisible = true; AppControl.shared.start(); AppControl.shared.sampler.set(pace: Double(option("--pace") ?? "") ?? 0.5, needs: .everything)
        // A timer rather than a queued block: work sent to the main queue still has to run while pictures are being taken.
        Timer.scheduledTimer(withTimeInterval: Double(option("--seconds") ?? "") ?? 6, repeats: false) { _ in self.shoot() }
    }
    /// Each page in turn in a window nobody can see, drawn and handed to the window server as in ordinary use.
    private func bench(_ secs: Double) {
        func now() -> (all: Double, main: Double) { var r = rusage(); getrusage(RUSAGE_SELF, &r); func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }; return (s(r.ru_utime) + s(r.ru_stime), Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9) }
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func footprint() -> UInt64 { var i = rusage_info_v6(); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) } }; return i.ri_phys_footprint }
        window.alphaValue = 0; window.ignoresMouseEvents = true; window.orderBack(nil); Stopwatch.mark("window made"); let born = Date()
        shell.open(.overview); AppControl.shared.windowVisible = true; AppControl.shared.start(); while Store.shared.ticks == 0 { wait(0.01) }
        shell.displayIfNeeded(); CATransaction.flush(); Stopwatch.mark("first figures drawn")
        print("first figures after \(Int(Date().timeIntervalSince(born) * 1000)) ms"); wait(3)
        let only = option("--only")?.split(separator: ",").map(String.init)
        func measure(_ name: String) { wait(2.5); _ = Stopwatch.bill(); let a = now(), t = Store.shared.ticks, d = Date(); wait(secs); let b = now(), e = Date().timeIntervalSince(d), n = Double(max(Store.shared.ticks - t, 1))
            print(name.padding(toLength: 12, withPad: " ", startingAt: 0), "whole \(Fmt.fix((b.all - a.all) / e * 100, 2))% of a core, main thread \(Fmt.fix((b.main - a.main) / n * 1000, 1)) ms a look, engine \(Fmt.fix(Store.shared.engineCost * 1000, 1)) ms, memory \(Fmt.memory(footprint()))")
            let bill = Stopwatch.bill(); print("             in a second: " + bill.map { "\($0.0) \(Fmt.fix($0.1 / e, 2)) ms" }.joined(separator: ", ") + ", elsewhere \(Fmt.fix(max(0, (b.all - a.all) * 1000 - bill.reduce(0) { $0 + $1.1 }) / e, 2)) ms") }
        if only?.contains("resize") == true { pull(PageID.allCases.filter { only!.count == 1 || only!.contains("\($0)") }); exit(0) }
        for p in PageID.allCases where only == nil || only!.contains("\(p)") { shell.open(p); measure("\(p)"); if args.contains("--layers") { layers() }; if args.contains("--regions") { regions() } }
        if only == nil || only!.contains("inspector"), let g = Store.shared.top(.cpu, 1).first { shell.open(.processes); shell.inspect(g); measure("inspector"); shell.inspect(nil) }
        if only == nil || only!.contains("background") { window.orderOut(nil); AppControl.shared.windowVisible = false; AppControl.shared.restPictures(after: 0); wait(5); measure("background"); if args.contains("--regions") { regions() } }
        exit(0)
    }
    /// Pulls at the corner of the window on each page, as a person would, and times every step until the new picture is with the window server.
    private func pull(_ pages: [PageID]) {
        let live: @convention(block) (AnyObject) -> Bool = { _ in true }; class_replaceMethod(NSView.self, #selector(getter: NSView.inLiveResize), imp_implementationWithBlock(live), "B@:")      // as it is while a hand holds the corner
        Slate.hurry = true; for p in pages { shell.open(p); RunLoop.main.run(until: Date().addingTimeInterval(1.5)); var t: [Double] = [], own = 0.0; _ = Stopwatch.bill()
            for i in 0..<80 { let k = CGFloat(i < 40 ? i : 80 - i) * 9; let a = CACurrentMediaTime(), b = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID); window.setFrame(CGRect(x: 40, y: 40, width: 1120 + k, height: 720 + k * 0.6), display: true); CATransaction.flush(); t.append((CACurrentMediaTime() - a) * 1000); own += Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - b) / 1e6; RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
            t.sort(); print("resize \(p)".padding(toLength: 20, withPad: " ", startingAt: 0), "\(Fmt.fix(own / 80, 1)) ms of work a step; \(Fmt.fix(t[40], 1)) ms on the clock, one in ten over \(Fmt.fix(t[72], 1)) ms, worst \(Fmt.fix(t[79], 1)) ms: " + Stopwatch.bill().prefix(9).map { "\($0.0) \(Fmt.fix($0.1 / 80, 1))" }.joined(separator: ", ")) }
        window.setContentSize(CGSize(width: 1280, height: 830))
    }
    /// Which kinds of memory count towards the total, largest first. The numbers are the VM_MEMORY_ tags of <mach/vm_statistics.h>.
    private func regions() {
        var sums: [UInt32: (own: Int, out: Int, all: Int, n: Int)] = [:], a: mach_vm_address_t = 0; let page = Int(vm_page_size)
        while true {
            var size: mach_vm_size_t = 0, depth: natural_t = 1024, i = vm_region_submap_info_64(), n = mach_msg_type_number_t(MemoryLayout<vm_region_submap_info_64>.size / MemoryLayout<Int32>.size)
            let k = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: Int32.self, capacity: Int(n)) { mach_vm_region_recurse(mach_task_self_, &a, &size, &depth, $0, &n) } }; if k != KERN_SUCCESS { break }
            var s = sums[i.user_tag] ?? (0, 0, 0, 0); s.own += Int(i.pages_dirtied) * page; s.out += Int(i.pages_swapped_out) * page; s.all += Int(i.pages_resident) * page; s.n += 1; sums[i.user_tag] = s; a += size
        }
        var h = malloc_statistics_t(); malloc_zone_statistics(nil, &h); func mb(_ n: Int) -> String { Fmt.fix(Double(n) / 1_048_576, 1) }
        print("  heap: \(h.blocks_in_use) pieces in use, \(mb(h.size_in_use)) MB of \(mb(h.size_allocated)) MB")
        var v = task_vm_info_data_t(), m = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<Int32>.size); _ = withUnsafeMutablePointer(to: &v) { $0.withMemoryRebound(to: Int32.self, capacity: Int(m)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &m) } }
        func q(_ n: Int64) -> String { mb(Int(n)) }
        print("  macOS counts \(mb(Int(v.phys_footprint))) MB: own \(mb(Int(v.internal))) + squeezed \(mb(Int(v.compressed))), graphics \(q(v.ledger_tag_graphics_footprint)) + squeezed \(q(v.ledger_tag_graphics_footprint_compressed)), kept for certain \(q(v.ledger_purgeable_nonvolatile)) + \(q(v.ledger_purgeable_novolatile_compressed)), lent \(q(v.ledger_purgeable_volatile)), media \(q(v.ledger_tag_media_footprint)), most ever \(q(v.ledger_phys_footprint_peak))")
        print("  pictures ready for use: " + [("frames", Panel.held), ("plant", Plant.held), ("dial and icon", Art.held)].map { "\($0.0) \(mb($0.1)) MB" }.joined(separator: ", "))
        for (t, s) in sums.sorted(by: { $0.value.own + $0.value.out > $1.value.own + $1.value.out }).prefix(14) where s.own + s.out > 300_000 { print("    kind \(t): \(mb(s.own)) MB changed, \(mb(s.out)) MB squeezed or swapped, \(mb(s.all)) MB present, in \(s.n)") }
    }
    /// What each layer holds, largest first.
    private func layers() {
        var all: [(Int, String)] = [], total = 0
        func walk(_ l: CALayer) {
            if let k = l.contents { let s = l.contentsScale; var b = Int(l.bounds.width * s * l.bounds.height * s) * (l.contentsFormat == .RGBA8Uint ? 4 : 8); if CFGetTypeID(k as CFTypeRef) == CGImage.typeID { let i = k as! CGImage; b = i.bytesPerRow * i.height }; total += b
                all.append((b, "\(l.delegate.map { "\(type(of: $0))" } ?? "\(type(of: l)) in \(l.superlayer?.delegate.map { "\(type(of: $0))" } ?? "?")") \(Int(l.bounds.width))x\(Int(l.bounds.height)) \(l.contentsFormat.rawValue)\(l.isOpaque ? " opaque" : "") \("\(l.contents!)".prefix(120))")) }
            l.sublayers?.forEach(walk)
        }
        if let l = window.contentView?.superview?.layer ?? shell.layer { walk(l) }
        print("  layers holding \(total / 1_000_000) MB in \(all.count)"); for x in all.sorted(by: { $0.0 > $1.0 }).prefix(22) { print("    \(x.0 / 1000) KB  \(x.1)") }
    }
    private func shoot() {
        AppControl.shared.sampler.set(paused: true); if let t = option("--keep-tape") { Tape.save(t) }; if args.contains("--record") { Archive.shared.flush(wait: true) }; let only = option("--only")?.split(separator: ",").map(String.init), looks = (option("--look") ?? "light,dark").split(separator: ",").map(String.init)
        // Ask for every icon once, wait, then draw.
        for g in Store.shared.groups { _ = Icons.shared.image(g.bundle, 17) }; for p in Store.shared.list { _ = Icons.shared.image(p.bundle, 17) }; Icons.shared.settle(); RunLoop.main.run(until: Date().addingTimeInterval(0.3)); Insights.shared.look(force: true)
        for look in looks {
            P = look == "dark" ? .night : .day; Art.turn(); window.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua); window.backgroundColor = P.ground.ns; shell.restyleTree()
            func want(_ n: String) -> Bool { only == nil || only!.contains(n) }
            if want("startup") || want("ask") { let end = Date().addingTimeInterval(15); Jobs.shared.refresh(); while !Jobs.shared.known && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }; for j in Jobs.shared.list where !j.bundle.isEmpty { _ = Icons.shared.image(j.bundle, 17); _ = Icons.shared.image(j.bundle, 24) }; Icons.shared.settle(); RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
            func shot(_ n: String) { shell.tick(); RunLoop.main.run(until: Date().addingTimeInterval(n == "disk" ? 0.8 : 0.15)); Renderer.save(shell, folder.appendingPathComponent("\(n)-\(look).png")) }
            for p in PageID.allCases where want("\(p)") { shell.open(p); shot("\(p)")
                if let s = (shell.current as? ScrollPage)?.canvas, s.bounds.height > shell.holder.bounds.height + 40 { Renderer.save(s, folder.appendingPathComponent("\(p)-whole-\(look).png")) } }
            if want("tree") { shell.open(.processes); shell.processes.show(mode: .tree); shot("tree"); shell.processes.show(mode: .apps) }
            if want("folders") { shell.open(.processes); shell.processes.show(mode: .folders); shot("folders"); shell.processes.show(mode: .apps) }
            if only?.contains("holders") == true {
                shell.whoUses(CommandLine.arguments.firstIndex(of: "--place").map { CommandLine.arguments[$0 + 1] } ?? NSHomeDirectory()); let end = Date().addingTimeInterval(20); while !Holders.shared.known && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }; RunLoop.main.run(until: Date().addingTimeInterval(0.4)); shot("holders")
                let d = DropNote(); d.name = "Render 04.mov"; d.frame = shell.holder.frame; shell.addSubview(d); shot("drop"); d.removeFromSuperview(); shell.processes.look(for: "")
            }
            if only?.contains("silent") == true, let g = Store.shared.groups.first(where: { $0.name == "Google Chrome" }) ?? Store.shared.top(.memory, 9).first(where: { $0.lead?.who.kind == .app }), let l = g.lead {
                let s = Silence.shared; s.ask = { _ in [l.pid] }; s.take([l.pid], since: Store.shared.host.epoch - 42); Insights.shared.look(force: true); shell.open(.overview); shot("silent-overview"); shell.open(.processes); shell.processes.look(for: String(g.name.prefix(6))); shell.inspect(g); shell.processes.table.select(-1); shot("silent-processes"); shell.inspect(nil); shell.processes.look(for: ""); s.forget()
            }
            if want("ask") { shell.open(.overview); for (n, t) in [("ask", ""), ("ask-quit", "quit cl"), ("ask-find", "me")] { shell.askAnything(t); shot(n); shell.stopAsking() } }
            if want("search") { shell.open(.processes); shell.processes.look(for: "python"); shot("search"); shell.processes.look(for: "") }
            if want("hover") { shell.open(.cpu); shell.tick(); if let s = (shell.current as? ScrollPage)?.canvas, let t = s.subviews.compactMap({ $0 as? TimeChart }).first { shell.layoutSubtreeIfNeeded(); t.point(t.bounds.width - 90); shot("hover"); t.point(nil) } }
            if want("past") { shell.open(.history); shell.tick(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); shell.layoutSubtreeIfNeeded(); if let h = shell.current as? HistoryPage { h.chart.point(h.chart.latest); shot("past"); h.chart.point(nil) } }
            if want("inspector"), let g = Store.shared.top(.cpu, 40).first(where: { !$0.system && $0.procs.contains(where: \.isMine) }) { shell.open(.processes); shell.inspect(g); shell.processes.table.select(Int64(g.id)); shot("inspector"); shell.inspector.open(tab: "Past"); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); shot("inspector-past"); shell.inspector.open(tab: "Now"); if let p = g.procs.filter(\.isMine).max(by: { $0.steady.cpu < $1.steady.cpu }) { shell.inspect(p); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); for t in ["Now", "Details", "Files", "Network", "Threads"] { shell.inspector.open(tab: t); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); shot("inspector-\(t)") } }; shell.inspect(nil) }
            if want("glance") { let g = Glance(); let w = NSWindow(contentRect: CGRect(origin: .zero, size: Glance.size), styleMask: .borderless, backing: .buffered, defer: false), o = OnWall(g); w.contentView = o; Renderer.save(o, folder.appendingPathComponent("glance-\(look).png")) }
            if want("companion") { let g = Companion.Face(); let w = NSWindow(contentRect: CGRect(origin: .zero, size: Companion.size), styleMask: .borderless, backing: .buffered, defer: false), o = OnWall(g, radius: 12); w.contentView = o; g.tick(); Renderer.save(o, folder.appendingPathComponent("companion-\(look).png")) }
            if want("menubar") { let i = Figure.strip(Figure.allCases, Store.shared.host, load: max(Store.shared.host.cpu, Store.shared.host.gpu.utilization)); if let c = CGContext(data: nil, width: Int(i.size.width * 4), height: Int(i.size.height * 4), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) { c.setFillColor(.hex(0xE8E8E8)); c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height)); c.scaleBy(x: 4, y: 4); NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false); i.draw(in: NSRect(origin: .zero, size: i.size)); NSGraphicsContext.restoreGraphicsState(); if let p = c.makeImage() { try? NSBitmapImageRep(cgImage: p).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("menubar-\(look).png")) } } }
            if want("settings") { let f = SettingsWindow().form(), w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: f.height), styleMask: .borderless, backing: .buffered, defer: false); w.contentView = f; Renderer.save(f, folder.appendingPathComponent("settings-\(look).png")) }
        }
        print("ticks \(Store.shared.ticks), \(Store.shared.list.count) processes"); exit(0)
    }
    /// EngineRoom --icon <folder>: the app icon at every size macOS asks for.
    static func icon(_ folder: String) {
        for s in [16, 32, 128, 256, 512] { for k in [1, 2] {
            guard let i = Telegraph.bitmap(s * k, { if s * k <= 32 { Telegraph.badge($0, $1, load: 50) } else { Telegraph.icon($0, $1, load: 62, plain: s * k < 256) } }) else { continue }
            try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png")) } }
    }
}
