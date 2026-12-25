//  Resources.swift
//  A page each for the processor, memory, graphics, energy and storage.

import AppKit
import EngineC

private func rest(_ y: CGFloat) -> CGFloat { y + 26 }

// MARK: Processor

final class CPUPage: ScrollPage {
    private let readout = Readout(), grid = CoreGrid(), list = TopList(.cpu, rows: 12, title: "Using it most"), facts = Facts()
    private let chart = TimeChart("Load", .stacked, who: .cpu, [.init(name: "Programs", series: .user, color: { P.hue(.cpu) }), .init(name: "The system itself", series: .sys, color: { P.behind(.cpu) })])
    override var needs: Sampler.Needs { [.clocks, .power, .heat] }
    override var heading: String { Store.shared.chip }
    override var give: ClosedRange<CGFloat> { -50...340 }
    override var shape: CGFloat { facts.height + CGFloat(Store.shared.clusters.count) }
    /// Highest clock of each kind of core, from the chip's own table.
    private lazy var tops: [String: Float] = {
        var out: [String: Float] = [:]; let s = Store.shared
        for cl in s.clusters { guard let first = cl.cores.first, let t = s.topology.first(where: { Int($0.index) == first }) else { continue }
            var mhz = [UInt32](repeating: 0, count: 64); let n = Int(er_cluster_clocks(t.cluster, t.type, &mhz, 64)); out[cl.name] = Float(mhz.prefix(max(n, 0)).max() ?? 0) }
        return out
    }()
    override func build() {
        super.build(); chart.top = { 100 }; chart.format = { Fmt.whole($0) }; facts.title = "Details"; facts.columns = 3; canvas.add(readout, chart, grid, list, facts)
        list.onPick = { [weak self] in self?.shell.inspect($0) }; list.onTitle = { [weak self] in self?.sorted("cpu") }
    }
    private func sorted(_ id: String) { shell.open(.processes); shell.processes.table.sort(by: id, ascending: false) }
    override func arrange(_ w: CGFloat) -> CGFloat {
        let side = clamp(w * 0.32, 260, 380), gw = w - side - 34, up = max(slack, 0), taller = min(up * 0.5, 180).rounded()
        grid.cell = 58 + min(((up - taller) / grid.rows(gw)).rounded(.down), 40)
        place(readout, 0, 6, w, Readout.height); var y = rest(6 + Readout.height) - 6; let ch = 226 + taller + min(slack, 0)
        place(chart, 0, y, w, ch); y = rest(y + ch); let gh = grid.height(gw); place(grid, 0, y, gw, gh)
        list.rows = max(6, Int((gh - Head.height) / TopList.rowHeight)); place(list, w - side, y, side, max(gh, list.height)); y = rest(y + max(gh, list.height)) - 10
        place(facts, 0, y, w, facts.height); return y + facts.height
    }
    override func tick() {
        let s = Store.shared, h = s.host, cores = h.cpu / 100 * Float(s.coreCount), top = s.top(.cpu, 1).first
        let v = Fmt.whole(h.cpu); readout.figures = [(String(v.dropLast()), "%")]
        readout.line = "Equal to \(Fmt.fix(Double(cores), 1)) of its \(s.coreCount) cores flat out." + (top.map { h.cpu > 3 ? " \($0.name) is asking for the most." : "" } ?? "")
        readout.dials = [.init("Programs", Fmt.whole(h.user), "user"), .init("System", Fmt.whole(h.sys), "kernel"),
                         .init("Load average", Fmt.fix(h.load[0], 1), "for \(s.coreCount) cores"),
                         .init("Temperature", Fmt.celsius(h.heat.cpu), h.heat.cpu.isFinite ? "hottest core" : "not reported"), .init("Power", Fmt.watts(h.cpuWatts), "cores only"), .init("Fastest clock", Fmt.clock(h.coreMHz.max() ?? 0), "right now")]
        facts.items = s.clusters.map { cl in .init(label: "\(cl.cores.count) \(cl.name) cores", value: (tops[cl.name] ?? 0) > 0 ? "up to " + Fmt.clock(tops[cl.name]!) : "") }
            + [.init(label: "Load average", value: h.load.map { Fmt.fix($0, 1) }.joined(separator: "  "), note: "1, 5 and 15 minutes"), .init(label: "Processes", value: Fmt.count(h.processes)), .init(label: "Threads", value: Fmt.count(h.threads)),
               .init(label: "Running since", value: Fmt.date(s.bootEpoch)), .init(label: "Memory traffic", value: h.memRead >= 0 ? "\(Fmt.fix(Double(h.memRead + h.memWrite), 1)) GB/s" : "–"), .init(label: "Slowed by heat", value: ["No", "Slightly", "Yes", "Badly", "Asleep"][clamp(h.thermal, 0, 4)]),
               .init(label: "Belongs to no program", value: Entity.format(.cpu, s.untraced), note: "interrupts, or just ended")]
        for v in [readout, chart, grid, list] as [NSView] { v.needsDisplay = true }
    }
}

// MARK: Memory

final class MemoryPage: ScrollPage {
    private let readout = Readout(), layers = MemoryLayers(), map = Treemap(), mapHead = SectionHead("Who holds it", "counting what is compressed or swapped out"), swapFacts = Facts()
    private let chart = TimeChart("Over time", .stacked, who: .memory, [.init(name: "Wired", series: .wired, color: { P.memory[0] }), .init(name: "Apps", series: .app, color: { P.memory[1] }), .init(name: "Compressed", series: .compressed, color: { P.memory[2] }), .init(name: "Cached files", series: .cached, color: { P.memory[3] })])
    private let swap = TimeChart("Swap on the SSD", .lines, [.init(name: "Swap", series: .swap, color: { P.hue(.memory) })])
    private let strain = TimeChart("Pressure", .lines, [.init(name: "Pressure", series: .pressure, color: { P.hue(.memory) })])
    override var heading: String { let t = Store.shared.host.memory.total; return t > 0 ? "\(Fmt.fix(Double(t) / 1_073_741_824, 0)) GB, shared by the processor and graphics" : "" }
    override func build() {
        super.build(); chart.top = { Float(max(Store.shared.host.memory.total, 1)) }; chart.format = { Fmt.memory(UInt64(max($0, 0))) }
        swap.binary = true; swap.least = 256e6; swap.format = { Fmt.memory(UInt64(max($0, 0))) }; swap.hidesRanges = true; strain.top = { 100 }; strain.hidesRanges = true
        swapFacts.title = "Details"; canvas.add(readout, layers, chart, mapHead, map, swap, strain, swapFacts)
        map.onPick = { [weak self] in self?.shell.inspect($0) }
    }
    override var give: ClosedRange<CGFloat> { -130...260 }
    override var shape: CGFloat { swapFacts.height }
    override func arrange(_ w: CGFloat) -> CGFloat {
        place(readout, 0, 6, w, Readout.height); var y = rest(6 + Readout.height) - 4
        place(layers, 0, y, w, MemoryLayers.height); y = rest(y + MemoryLayers.height) - 10
        place(mapHead, 0, y, w, Head.height); y += Head.height; let up = max(slack, 0), less = min(slack, 0), mh = (clamp(w * 0.29, 240, 340) + up * 0.45 + less * 0.55).rounded(); place(map, -1, y, w + 2, mh); y = rest(y + mh)
        let ch = 220 + slack - (up * 0.45 + less * 0.55).rounded(); place(chart, 0, y, w, ch); y = rest(y + ch); let g: CGFloat = 34, t = (w - g * 2) / 3
        place(strain, 0, y, t, 170); place(swap, t + g, y, t, 170); place(swapFacts, (t + g) * 2, y, t, max(170, swapFacts.height)); return y + max(170, swapFacts.height)
    }
    override func tick() {
        let h = Store.shared.host, m = h.memory; if m.total == 0 { return }
        let used = Fmt.memoryParts(m.total - m.free - m.cached), strainNow = 100 - m.available_percent, moving = h.swapIn + h.swapOut, short = moving > 50e6
        readout.figures = [(used.0, used.1)]
        readout.line = m.pressure >= 4 ? "Out of room. macOS is squeezing hard and leaning on the SSD." : m.pressure >= 2 ? "Getting tight. macOS is compressing and swapping to keep up." : short ? "Short of room. \(Fmt.rate(moving)) is moving to and from the SSD, which slows things down."
            : m.swap_used > 1_073_741_824 ? "Held by apps and macOS, with another \(Fmt.memory(m.swap_used)) moved out to the SSD." : "Held by apps and macOS. The rest is free, or can be freed at once."
        readout.dials = [.init("Pressure", "\(clamp(strainNow, 0, 100))%", m.pressure >= 4 ? "critical" : m.pressure >= 2 ? "tight" : short ? "swapping hard" : "comfortable"), .init("Swap", Fmt.memory(m.swap_used), m.swap_used == 0 ? "none needed" : "kept on the SSD"),
                         .init("Coming back", Fmt.rate(h.swapIn), "from swap"), .init("Going out", Fmt.rate(h.swapOut), "to swap"), .init("Traffic", h.memRead >= 0 ? "\(Fmt.fix(Double(h.memRead + h.memWrite), 0)) GB/s" : "–", "read and written")]
        swapFacts.items = [.init(label: "Fitted", value: Fmt.memory(m.total)), .init(label: "Could be freed", value: "\(m.available_percent)%"), .init(label: "Compressed to", value: m.compressed > 0 && m.compressor_holds > m.compressed ? "\(Fmt.fix(Double(m.compressed) / Double(m.compressor_holds) * 100, 0))% of its size" : "–"),
                           .init(label: "Swap file size", value: Fmt.memory(m.swap_total)), .init(label: "Swapped in since start", value: Fmt.memory(m.swapins)), .init(label: "Swapped out since start", value: Fmt.memory(m.swapouts))]
        for v in [readout, layers, map, chart, swap, strain] as [NSView] { v.needsDisplay = true }
    }
    override var needs: Sampler.Needs { [.power] }
}

/// A heading on its own, for parts that have none built in.
final class SectionHead: Board {
    var title = ""
    var note = "" { didSet { if note != oldValue { needsDisplay = true } } }
    convenience init(_ t: String, _ n: String = "") { self.init(); title = t; note = n }
    override func paint(_ c: CGContext) { wipe(c, P.ground); Head.draw(c, title, note, in: bounds) }
}

// MARK: Graphics

final class GPUPage: ScrollPage {
    private let readout = Readout(), list = TopList(.gpu, rows: 8, title: "Using it most"), facts = Facts()
    private let chart = TimeChart("Load", .lines, who: .gpu, [.init(name: "GPU", series: .gpu, color: { P.hue(.gpu) })])
    private let watts = TimeChart("Power", .lines, [.init(name: "GPU", series: .gpuWatts, color: { P.hue(.gpu) }), .init(name: "Neural Engine", series: .aneWatts, color: { P.deep(.gpu) })]), clock = TimeChart("Clock", .lines, [.init(name: "Clock", series: .gpuClock, color: { P.hue(.gpu) })])
    private let memory = TimeChart("Graphics memory", .lines, [.init(name: "In use", series: .gpuMemory, color: { P.hue(.gpu) })])
    private lazy var topClock: Float = { var m = [UInt32](repeating: 0, count: 64); let n = Int(er_gpu_clocks(&m, 64)); return Float(m.prefix(max(n, 0)).max() ?? 0) }()
    override var needs: Sampler.Needs { [.clocks, .power, .heat] }
    override var heading: String { let g = Store.shared.host.gpu; return g.cores > 0 ? "\(string(g.model)), \(g.cores) cores" : "" }
    override func build() {
        super.build(); chart.top = { 100 }; watts.least = 4; watts.format = { Fmt.watts($0) }; clock.least = 500; clock.format = { Fmt.clock($0) }; memory.binary = true; memory.least = 512e6; memory.format = { Fmt.memory(UInt64(max($0, 0))) }
        for c in [watts, clock, memory] { c.hidesRanges = true }; facts.title = "Details"; canvas.add(readout, chart, watts, clock, memory, list, facts); list.onPick = { [weak self] in self?.shell.inspect($0) }
    }
    override var give: ClosedRange<CGFloat> { -70...330 }
    override var shape: CGFloat { facts.height }
    override func arrange(_ w: CGFloat) -> CGFloat {
        let up = max(slack, 0), less = min(slack, 0), more = Int(up * 0.2 / TopList.rowHeight); list.rows = 6 + more
        let left = up - CGFloat(more) * TopList.rowHeight, ch = (240 + left * 0.6 + less * 0.65).rounded(), sh = (170 + left * 0.4 + less * 0.35).rounded()
        place(readout, 0, 6, w, Readout.height); var y = rest(6 + Readout.height) - 6
        place(chart, 0, y, w, ch); y = rest(y + ch); let g: CGFloat = 34, t = (w - g * 2) / 3
        place(watts, 0, y, t, sh); place(clock, t + g, y, t, sh); place(memory, (t + g) * 2, y, t, sh); y = rest(y + sh)
        let half = (w - g) / 2, h = max(list.height, facts.height); place(list, 0, y, half, h); place(facts, half + g, y, half, h); return y + h
    }
    override func tick() {
        let s = Store.shared, h = s.host, g = h.gpu, top = s.top(.gpu, 1).first, v = Fmt.whole(g.utilization); readout.figures = [(String(v.dropLast()), "%")]
        readout.line = g.utilization < 1 ? "Resting." : top.map { "\($0.name) is using \($0.steady.gpu > g.utilization * 0.6 ? "most of it" : "more than anything else")." } ?? ""
        readout.dials = [.init("Clock", Fmt.clock(h.gpuMHz), topClock > 0 ? "of \(Fmt.clock(topClock))" : ""), .init("Power", Fmt.watts(h.gpuWatts), "graphics cores"), .init("Temperature", Fmt.celsius(h.heat.gpu), h.heat.gpu.isFinite ? "hottest spot" : "not reported"),
                         .init("Memory", Fmt.memory(g.in_use), "in use"), .init("Neural Engine", Fmt.watts(h.aneWatts), h.aneWatts < 0 ? "not reported" : h.aneWatts < 0.005 ? "resting" : "running AI models")]
        facts.items = [.init(label: "Chip", value: string(g.model)), .init(label: "Cores", value: "\(g.cores)"), .init(label: "Top clock", value: Fmt.clock(topClock)), .init(label: "Memory in use", value: Fmt.memory(g.in_use)), .init(label: "Memory reserved", value: Fmt.memory(g.allocated)), .init(label: "Apps using it now", value: Fmt.count(s.groups.filter { $0.steady.gpu > 0.05 }.count))]
        for v in [readout, chart, watts, clock, memory, list] as [NSView] { v.needsDisplay = true }
    }
}

// MARK: Energy

final class EnergyPage: ScrollPage {
    private let readout = Readout(), list = TopList(.energy, rows: 9, title: "Drawing the most"), heat = Bars("Temperatures"), fans = Bars("Fans"), battery = Facts(), awake = Lines("Keeping the Mac awake", none: "Nothing is stopping it from sleeping")
    private let chart = TimeChart("Power", .stacked, who: .energy, [.init(name: "Processor", series: .cpuWatts, color: { P.hue(.cpu) }), .init(name: "Graphics", series: .gpuWatts, color: { P.hue(.gpu) }), .init(name: "The rest", series: .restWatts, color: { P.faint })])
    private let warmth = TimeChart("Heat", .lines, [.init(name: "Processor", series: .heatCPU, color: { P.hue(.cpu) }), .init(name: "Graphics", series: .heatGPU, color: { P.hue(.gpu) }), .init(name: "SSD", series: .heatSSD, color: { P.hue(.disk) })])
    override var needs: Sampler.Needs { [.power, .heat] }
    override var heading: String { let b = Store.shared.host.battery; return b.plugged ? "On the mains" : b.present ? "On battery" : "" }
    override func build() {
        super.build(); chart.least = 20; chart.format = { Fmt.watts($0) }; warmth.top = { 120 }; warmth.format = { $0 <= 0 ? "0" : Fmt.fix(Double($0), 0) + "°" }; warmth.hidesRanges = true
        battery.title = "Battery"; canvas.add(readout, chart, warmth, list, heat, fans, battery, awake); list.onPick = { [weak self] in self?.shell.inspect($0) }
    }
    /// Everything that keeps the Mac from sleeping, and how many of them there is room for.
    private var holding: [Lines.Item] = [], most = 4
    private func fill() { awake.side = holding.count > most ? "and \(holding.count - most) more" : ""; awake.items = Array(holding.prefix(most)) }
    override var give: ClosedRange<CGFloat> { -70...330 }
    override var shape: CGFloat { heat.height + fans.height * 3 + battery.height * 7 + CGFloat(holding.count) * 1000 }
    override func arrange(_ w: CGFloat) -> CGFloat {
        let up = max(slack, 0), extra = Int(up * 0.45 / Lines.step), ch = 240 + min(up - CGFloat(extra) * Lines.step, 200) + min(slack, 0); most = 4 + extra; fill()
        place(readout, 0, 6, w, Readout.height); var y = rest(6 + Readout.height) - 6; let g: CGFloat = 34
        let a = w * 0.6 - g / 2, b = w * 0.4 - g / 2; place(chart, 0, y, a, ch); place(warmth, a + g, y, b, ch); y = rest(y + ch)
        let t = (w - g * 2) / 3, mid = heat.height + 14 + fans.height, av = max(awake.height, 80), tall = max(mid, battery.height + 18 + av)
        list.rows = clamp(Int((tall - Head.height) / TopList.rowHeight), 9, 24); place(list, 0, y, t, list.height)
        place(heat, t + g, y, t, heat.height); place(fans, t + g, y + heat.height + 14, t, fans.height)
        place(battery, (t + g) * 2, y, t, battery.height); place(awake, (t + g) * 2, y + battery.height + 18, t, av)
        return y + max(list.height, tall)
    }
    override func tick() {
        let s = Store.shared, h = s.host, b = h.battery, w = h.totalWatts, p = Fmt.wattParts(w.isFinite ? w : max(h.cpuWatts, 0) + max(h.gpuWatts, 0)); readout.figures = [(p.0, p.1)]
        // The battery figure is worked out from its own capacity, so it holds for any Mac.
        let full = Double(b.max_mah) / 1000 * Double(b.volts > 0 ? b.volts : 11.4)
        readout.line = !w.isFinite ? "Processor and graphics only; this Mac does not report the total." : b.present && full > 10 && w > 2 ? "For the whole Mac. At this rate a full battery would last \(Fmt.duration(full / Double(w) * 3600))." : "For the whole Mac."
        var d: [Readout.Dial] = [.init("Processor", Fmt.watts(h.cpuWatts), "cores"), .init("Graphics", Fmt.watts(h.gpuWatts), "cores"), .init("The rest", w.isFinite ? Fmt.watts(max(0, w - max(h.cpuWatts, 0) - max(h.gpuWatts, 0))) : "–", "screen, memory")]
        if b.present { d.append(.init("Battery", "\(b.percent)%", b.charging ? (b.minutes_left > 0 ? "full in \(Fmt.duration(Double(b.minutes_left) * 60))" : "charging") : b.plugged ? "holding" : b.minutes_left > 0 ? "\(Fmt.duration(Double(b.minutes_left) * 60)) left" : "running down")) }
        d.append(.init("Heat", ["Fine", "Warm", "Hot", "Very hot", "Asleep"][clamp(h.thermal, 0, 4)], h.thermal == 0 ? "no slowdown" : "slowed to cool")); if b.plugged && b.adapter_watts > 0 { d.append(.init("Adapter", "\(b.adapter_watts) W", w.isFinite ? "\(Fmt.whole(100 * w / Float(b.adapter_watts))) used" : "")) }
        readout.dials = d
        let t = h.heat; heat.items = [("Processor", t.cpu, Resource.cpu as Resource?), ("Graphics", t.gpu, .gpu), ("SSD", t.ssd, .disk), ("Battery", t.battery, .energy), ("Wireless", t.wireless, .network), ("Air inside", t.air, nil)].compactMap { $0.1.isFinite ? Bars.Item($0.0, Fmt.celsius($0.1), share: ($0.1 - 15) / 95, $0.2.map(P.hue) ?? P.faint) : nil }
        fans.items = h.fans.enumerated().map { i, f in
            let now = Fmt.fix(Double(f.rpm), 0), flat = f.max > 0 && f.rpm > f.max * 0.98                 // at full speed they run a little over the rated figure
            return Bars.Item(h.fans.count == 2 ? ["Left", "Right"][i] : "Fan \(i + 1)", f.rpm < 1 ? "Still" : flat ? now + " rpm, full speed" : now + (f.max > 0 ? " of " + Fmt.fix(Double(f.max), 0) : "") + " rpm", share: f.max > 0 ? f.rpm / f.max : 0, P.brass)
        }; fans.side = h.fans.isEmpty ? "None in this Mac" : ""
        battery.items = !b.present ? [.init(label: "No battery", value: "")] : [.init(label: "Condition", value: b.design_mah > 0 ? "\(Fmt.fix(Double(b.max_mah) / Double(b.design_mah) * 100, 0))% of new" : "–"), .init(label: "Charge cycles", value: Fmt.count(Int(b.cycles))),
            .init(label: b.watts < -0.05 ? "Giving" : "Taking in", value: abs(b.watts) < 0.05 ? "Nothing" : Fmt.watts(abs(b.watts))), .init(label: "Temperature", value: Fmt.celsius(b.celsius)), .init(label: "Holds when full", value: full > 1 ? "\(Fmt.fix(full, 0)) Wh" : "–")]
        holding = Insights.shared.awake.map { a in Lines.Item(title: a.name, text: (a.reason.isEmpty ? "Gave no reason" : a.reason) + (a.display ? ", keeps the display on too" : ""), value: a.since > 0 ? Fmt.duration(max(0, h.epoch - a.since)) : "") }; fill()
        for v in [readout, chart, warmth, list] as [NSView] { v.needsDisplay = true }
    }
}

// MARK: Storage

final class DiskPage: ScrollPage {
    private let readout = Readout(), list = TopList(.disk, rows: 9, title: "Using it most"), volumes = Bars("Volumes", tall: true), health = Facts(), drives = Lines("Drives", none: "None found")
    private let chart = TimeChart("Traffic", .mirrored, who: .disk, [.init(name: "Read", series: .diskRead, color: { P.hue(.disk) }), .init(name: "Written", series: .diskWrite, color: { P.deep(.disk) })])
    private var ssd = er_ssd_health(), asked = 0.0, answered = false
    override var needs: Sampler.Needs { [.heat] }
    override var heading: String { if let v = Store.shared.host.volumes.first(where: { $0.mount == "/" }) { return "\(Fmt.storage(v.free)) free on \(v.name)" }; return "" }
    override func build() {
        super.build(); chart.least = 1e6; chart.format = { Fmt.rate($0) }; health.title = "Built-in SSD"; canvas.add(readout, chart, list, volumes, health, drives); list.onPick = { [weak self] in self?.shell.inspect($0) }
    }
    override var give: ClosedRange<CGFloat> { -70...330 }
    override var shape: CGFloat { volumes.height + health.height * 3 + drives.height * 7 }
    override func arrange(_ w: CGFloat) -> CGFloat {
        let up = max(slack, 0), more = Int(up * 0.4 / TopList.rowHeight), ch = 250 + min(up - CGFloat(more) * TopList.rowHeight, 210) + min(slack, 0); list.rows = 9 + more
        place(readout, 0, 6, w, Readout.height); var y = rest(6 + Readout.height) - 6; let g: CGFloat = 34
        place(chart, 0, y, w, ch); y = rest(y + ch); let t = (w - g * 2) / 3
        place(list, 0, y, t, list.height); place(volumes, t + g, y, t, volumes.height); place(health, (t + g) * 2, y, t, health.height); place(drives, (t + g) * 2, y + health.height + 18, t, drives.height)
        return y + max(list.height, volumes.height, health.height + 18 + drives.height)
    }
    override func opened() { asked = 0 }
    private func offer(_ v: Volume) {
        let m = NSMenu(); m.addItem(MenuItem("Open \(v.name) in the Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: v.mount)) })
        if v.mount != "/" { m.addItem(MenuItem("Who Is Using It") { [weak self] in self?.shell.whoUses(v.mount) }) }
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    override func tick() {
        let s = Store.shared, h = s.host, r = Fmt.rateParts(h.diskRead), w = Fmt.rateParts(h.diskWrite)
        if h.time - asked > 60 { asked = h.time; DispatchQueue.global(qos: .userInitiated).async { [weak self] in var x = er_ssd_health(); let ok = er_ssd(&x); DispatchQueue.main.async { guard let s = self else { return }; s.answered = true; if ok { s.ssd = x }; s.tick(); s.needsLayout = true } } }
        readout.figures = [(r.0, (r.1 + " read").trimmingCharacters(in: .whitespaces)), (w.0, (w.1 + " written").trimmingCharacters(in: .whitespaces))]
        let all = h.diskRead + h.diskWrite; readout.line = all < 100_000 ? "Next to nothing is being read or written." : s.top(.disk, 1).first.flatMap { $0.steady.disk > all * 0.25 ? "\($0.name) is moving the most." : nil } ?? "No single program stands out."
        let busy = h.disks.filter { $0.readOps + $0.writeOps > 0 }.max { $0.readOps + $0.writeOps < $1.readOps + $1.writeOps }
        readout.dials = [.init("Requests", Fmt.fix(Double(h.diskReadOps + h.diskWriteOps), 0), "a second"), .init("Each takes", busy.map { $0.latency > 0 ? Fmt.fix(Double($0.latency), $0.latency < 10 ? 2 : 0) + " ms" : "–" } ?? "–", "on average"), .init("Temperature", ssd.valid ? "\(ssd.celsius) °C" : Fmt.celsius(h.heat.ssd), "SSD"), .init("Wear", ssd.valid ? "\(ssd.percent_used)%" : "–", "of its rated life")]
        let shares = h.volumes.filter(\.worthShowing).sorted { ($0.mount == "/" ? 0 : $0.local ? 1 : 2, $0.name) < ($1.mount == "/" ? 0 : $1.local ? 1 : 2, $1.name) }
        volumes.items = shares.enumerated().map { i, v in
            let used = Float(Double(v.total - v.free) / Double(v.total)), twin = shares.prefix(i).first { $0.shares(diskWith: v) }
            let kind = v.mount == "/" ? "Startup disk" : twin != nil ? "The same disk as \(twin!.name)" : !v.local ? "Shared over the network" : v.readOnly ? "Read only" : "On this Mac"
            return Bars.Item(v.name, "\(Fmt.storage(v.free)) free", note: "\(kind), \(Fmt.storage(v.total)), \(Fmt.whole(used * 100)) full", share: used, used > 0.95 ? P.critical : P.hue(.disk)) { [weak self] in self?.offer(v) }
        }
        health.items = !ssd.valid ? [.init(label: answered ? "Not reported by this Mac" : "Asking the SSD", value: "")] : [.init(label: "Life used", value: "\(ssd.percent_used)%"), .init(label: "Spare blocks", value: "\(ssd.spare)%"), .init(label: "Written so far", value: Fmt.storage(ssd.bytes_written)), .init(label: "Read so far", value: Fmt.storage(ssd.bytes_read)),
            .init(label: "Switched on for", value: Fmt.duration(Double(ssd.power_hours) * 3600)), .init(label: "Times started", value: Fmt.count(Int(ssd.power_cycles))), .init(label: "Cut off without warning", value: Fmt.count(Int(ssd.unsafe_shutdowns))), .init(label: "Errors", value: Fmt.count(Int(ssd.media_errors)))]
        drives.items = h.disks.map { d in Lines.Item(title: d.name.isEmpty ? d.bsd : d.name, text: "\(d.image ? "A file opened as a disk" : d.internal ? "Built in" : "External"), \(Fmt.storage(d.size)), \(Fmt.fix(Double(d.readOps + d.writeOps), 0)) requests a second", value: Fmt.rate(d.read + d.write)) }
        for v in [readout, chart, list] as [NSView] { v.needsDisplay = true }
    }
}
