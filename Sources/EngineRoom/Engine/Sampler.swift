//  Sampler.swift
//  Reads the Mac on two background queues. The fast one makes a tick; the slow one keeps the
//  expensive readings (clocks, power, temperatures, sockets) fresh at a gentler pace.

import EngineC
import Foundation

final class Sampler {
    struct Needs: OptionSet {
        let rawValue: Int
        static let gpuByProcess = Needs(rawValue: 1), clocks = Needs(rawValue: 2), power = Needs(rawValue: 4)
        static let heat = Needs(rawValue: 8), sockets = Needs(rawValue: 16), network = Needs(rawValue: 32)
        static let everything: Needs = [.gpuByProcess, .clocks, .power, .heat, .sockets, .network]
    }

    private let fast = DispatchQueue(label: "engine.fast", qos: .userInitiated)
    private let slow = DispatchQueue(label: "engine.slow", qos: .utility)
    private var fastTimer: DispatchSourceTimer?, slowTimer: DispatchSourceTimer?
    var onTick: ((Tick) -> Void)?
    private let lock = NSLock()

    // Shared between the queues, behind the lock.
    private var needs: Needs = .everything
    private var pace = 1.0, resting = false, slowly = false
    private var paused = false
    private struct SlowState {
        var hw = Sampler.unknown, heat = Heat(), fans: [er_fan] = [], watts = Float.nan, thermal = 0
        var battery = er_battery(), volumes: [Volume] = []
        var net: [Int32: NetUse] = [:], connections: [Connection] = [], connectionsNew = false, wide: [String: SIMD2<Float>] = [:], powerSure = false, netSure = false
    }
    private var shared = SlowState(), countersOpen = false
    private static let unknown: er_hw = { var h = er_hw(); h.cpu_watts = -1; h.gpu_watts = -1; h.ane_watts = -1; h.dram_watts = -1; h.mem_read_gbs = -1; h.mem_write_gbs = -1; return h }()
    struct NetUse { var rx: UInt64 = 0, tx: UInt64 = 0, inRate: Float = 0, outRate: Float = 0, localIn: Float = 0, localOut: Float = 0, sockets: Int32 = 0 }

    // Fast queue only.
    private struct Last {
        var start: UInt64, cpu: UInt64, sys: UInt64, fast: UInt64, energy: UInt64, read: UInt64, written: UInt64, wakeups: UInt64, instr: UInt64, cycles: UInt64
        var gpu: UInt64, comm: UInt64
        /// Where the figures came from: read directly, through its coalition, or not at all while it is starting or ending. The totals do not compare.
        var source: UInt32 = 0
    }
    private let buffer = UnsafeMutablePointer<er_proc>.allocate(capacity: 4096)
    private let clients = UnsafeMutablePointer<er_gpu_client>.allocate(capacity: 1024)
    private var last: [Int32: Last] = [:]
    private var lastTime: UInt64 = 0, lastGpuTime: UInt64 = 0
    private var ticks = [er_ticks](repeating: er_ticks(), count: 128), lastTicks: [er_ticks] = []
    private var lastDisks: [String: er_disk] = [:], lastLinks: [String: er_interface] = [:]
    private var lastMemory: er_memory?
    private var gpuShare: [Int32: Float] = [:], gpuTotals: [Int32: UInt64] = [:]
    private let namer = Namer()

    func start() {
        // Rates need two looks, so the first figures come a moment after the first look.
        fast.async { [self] in
            tick(quiet: true); Stopwatch.mark("first look done")
            fast.asyncAfter(deadline: .now() + 0.05) { [self] in tick(); Stopwatch.mark("second look done"); schedule() }
        }
        // A busy Mac is when a monitor is wanted most, so none of this waits its turn behind other people's work.
        slow.async(qos: .userInitiated, flags: .enforceQoS) { [self] in
            _ = er_net_start(); Stopwatch.mark("network open")
            var h = er_hw(); _ = er_hw_sample(Int32(ER_HW_ALL), &h); Stopwatch.mark("counters open")
            lock.lock(); countersOpen = true; lock.unlock()                     // the other queue leaves them alone until now
            _ = er_smc_open(); Stopwatch.mark("sensors open")
            slowPass(); Stopwatch.mark("first slow pass done"); fast.async { [self] in tick() }
            // Traffic by program needs a second look too.
            slow.asyncAfter(deadline: .now() + 0.65, qos: .userInitiated, flags: .enforceQoS) { [self] in slowPass(); Stopwatch.mark("traffic by program known"); fast.async { [self] in tick() } }
        }
    }

    /// resting: nobody is looking, so the processes are only gone through at every third look; that is where most of the work lies.
    /// slowly: the slow readings can wait for that look too.
    func set(pace p: Double, needs n: Needs, resting r: Bool = false, slowly l: Bool = false) {
        lock.lock(); let changed = p != pace || needs.contains(.network) != n.contains(.network) || l != slowly, more = !needs.isSuperset(of: n), woken = resting && !r; pace = p; needs = n; resting = r; slowly = l; lock.unlock()
        if woken { now() }
        if changed { fast.async { [self] in if fastTimer != nil { schedule() } } }
        if more || changed { slow.async { [self] in if slowTimer != nil { slowPass() } } }
    }
    func set(paused p: Bool) { lock.lock(); paused = p; lock.unlock() }
    /// One extra look, straight away.
    func now() { fast.async { [self] in tick() } }

    private func schedule() {
        lock.lock(); let p = pace, watched = needs.contains(.network), l = slowly; lock.unlock()
        fastTimer?.cancel(); beat = 0
        let t = DispatchSource.makeTimerSource(queue: fast)
        t.schedule(deadline: .now() + p, repeating: p, leeway: .milliseconds(p < 2 ? 30 : 500))
        t.setEventHandler { [weak self] in guard let s = self else { return }; s.lock.lock(); let r = s.resting; s.lock.unlock(); s.beat += 1; s.tick(light: r && s.beat % 3 != 0) }
        t.resume(); fastTimer = t
        slow.async { [self] in
            slowTimer?.cancel()
            let s = DispatchSource.makeTimerSource(queue: slow)
            s.schedule(deadline: .now() + 0.2, repeating: max(1, l ? p * 3 : p), leeway: .milliseconds(p < 2 ? 100 : 1000))
            s.setEventHandler(qos: watched ? .userInitiated : .utility, flags: .enforceQoS) { [weak self] in self?.slowPass() }
            s.resume(); slowTimer = s
        }
    }

    // MARK: The fast pass

    private static func cpuSeconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    private var beat = 0, lastFull: UInt64 = 0, counted = (0, 0)
    private func tick(quiet: Bool = false, light: Bool = false) {
        lock.lock(); let wants = needs, stop = paused, s = shared; if !light { shared.connectionsNew = false }; lock.unlock()
        if stop { lastTime = 0; lastFull = 0; return }
        let cost0 = Sampler.cpuSeconds()
        let now = er_now_ns(), n = light ? 0 : Stopwatch.cost("processes") { Int(er_processes(buffer, 4096)) }, whole = lastTime == 0 ? 0 : Double(now - lastTime) / 1e9
        if whole > 0 && whole < 0.05 { return }
        lastTime = now
        var host = HostSample()
        host.time = Double(er_continuous_ns()) / 1e9; host.epoch = Date().timeIntervalSince1970; host.interval = whole
        Stopwatch.cost("the Mac") { readHost(&host, s, whole) }
        if light {
            (host.processes, host.threads) = counted; let t = Tick(host: host, procs: [], born: [:], connections: nil, cost: Sampler.cpuSeconds() - cost0, light: true)
            DispatchQueue.main.async { [weak self] in self?.onTick?(t) }; return
        }
        let since = lastFull, dt = since == 0 ? 0 : Double(now - since) / 1e9; lastFull = now            // the processes may have been looked at longer ago

        // GPU time by process
        if wants.contains(.gpuByProcess) || lastGpuTime == 0 {
            let t = er_now_ns(), k = Int(er_gpu_clients(clients, 1024)), secs = lastGpuTime == 0 ? 0 : Double(t - lastGpuTime) / 1e9
            var totals: [Int32: UInt64] = [:]; totals.reserveCapacity(k)
            for i in 0..<k { totals[clients[i].pid, default: 0] += clients[i].gpu_ns }
            gpuShare.removeAll(keepingCapacity: true)
            if secs > 0 { for (pid, v) in totals { if let old = gpuTotals[pid], v > old { gpuShare[pid] = Float(Double(v - old) / 1e7 / secs) } } }
            gpuTotals = totals; lastGpuTime = t
        }
        let gpuSum = max(gpuShare.values.reduce(0, +), 1), gpuWatts = max(host.gpuWatts, 0)

        var out: [ProcSample] = []; out.reserveCapacity(n)
        var next: [Int32: Last] = [:]; next.reserveCapacity(n + 32)
        var born: [Int32: Identity] = [:], threads = 0
        let perSec = dt > 0 ? 1 / dt : 0
        for i in 0..<n {
            let p = buffer[i]
            var sample = ProcSample(raw: p, flow: Flow())
            let comm = withUnsafeBytes(of: p.comm) { $0.load(as: UInt64.self) &* 31 &+ $0.load(fromByteOffset: 8, as: UInt64.self) }
            let old = last[p.pid].flatMap { $0.start == p.start_us ? $0 : nil }
            if old == nil || old!.comm != comm {
                let w = namer.identify(p); born[p.pid] = w; if old != nil || host.epoch - Double(p.start_us) / 1e6 < 10 { young[p.pid] = (2, w) }
            } else if let y = young[p.pid] {
                let w = namer.identify(p), same = w.name == y.was.name && w.detail == y.was.detail && w.path == y.was.path && w.args == y.was.args
                if !same { born[p.pid] = w }; young[p.pid] = same && y.left <= 1 ? nil : (same ? y.left - 1 : 2, w)
            }
            if p.threads > 0 { threads += Int(p.threads) }
            // A process that appeared since the last look has used everything it has within this interval.
            let bornNow = old == nil && since > 0, source = p.flags & UInt32(ER_READABLE | ER_COALITION)
            if let o = old.flatMap({ $0.source == source ? $0 : nil }) ?? (bornNow ? Last(start: 0, cpu: 0, sys: 0, fast: 0, energy: 0, read: 0, written: 0, wakeups: 0, instr: 0, cycles: 0, gpu: 0, comm: 0) : nil), dt > 0,
               !(bornNow && Double(p.start_us) / 1e6 < host.epoch - dt - 2) {
                @inline(__always) func d(_ a: UInt64, _ b: UInt64) -> Double { a > b ? Double(a - b) * perSec : 0 }
                sample.flow.cpu = Float(d(p.cpu_ns, o.cpu) / 1e7); sample.flow.sys = Float(d(p.sys_ns, o.sys) / 1e7); sample.flow.fast = Float(d(p.fast_ns, o.fast) / 1e7)
                sample.flow.watts = Float(d(p.energy_nj, o.energy) / 1e9)
                sample.flow.diskRead = Float(d(p.disk_read, o.read)); sample.flow.diskWrite = Float(d(p.disk_written, o.written))
                sample.flow.wakeups = Float(d(p.wakeups, o.wakeups)); sample.flow.instructions = Float(d(p.instructions, o.instr) / 1e9); sample.flow.cycles = Float(d(p.cycles, o.cycles) / 1e9)
            }
            if let g = gpuShare[p.pid] { sample.flow.gpu = g; let w = gpuWatts * g / max(gpuSum, 1); sample.flow.gpuWatts = w; sample.flow.watts += w }
            sample.gpuNs = gpuTotals[p.pid] ?? 0
            if let u = s.net[p.pid] {
                sample.flow.netIn = u.inRate; sample.flow.netOut = u.outRate; sample.flow.localIn = u.localIn; sample.flow.localOut = u.localOut
                sample.netIn = u.rx; sample.netOut = u.tx; sample.sockets = u.sockets
            }
            next[p.pid] = Last(start: p.start_us, cpu: p.cpu_ns, sys: p.sys_ns, fast: p.fast_ns, energy: p.energy_nj, read: p.disk_read, written: p.disk_written, wakeups: p.wakeups, instr: p.instructions, cycles: p.cycles, gpu: 0, comm: comm, source: source)
            out.append(sample)
        }
        last = next; if !young.isEmpty { young = young.filter { next[$0.key] != nil } }
        host.processes = n; host.threads = threads; counted = (n, threads)
        if quiet { held = born; return }
        if !held.isEmpty { born.merge(held) { a, _ in a }; held = [:] }
        let t = Tick(host: host, procs: out, born: born, connections: s.connectionsNew ? s.connections : nil, cost: Sampler.cpuSeconds() - cost0)
        DispatchQueue.main.async { [weak self] in self?.onTick?(t) }
    }
    private var held: [Int32: Identity] = [:]
    /// A child begins as a copy of its parent and becomes something else a moment later, now and then by way of a third program and
    /// back under the short name it had. So whatever has just appeared or changed is looked up again at the next two looks.
    private var young: [Int32: (left: Int, was: Identity)] = [:]

    private func readHost(_ h: inout HostSample, _ s: SlowState, _ dt: Double) {
        // Processor
        let n = Int(er_cpu_ticks(&ticks, 128))
        h.cores = [Float](repeating: 0, count: n)
        if lastTicks.count == n {
            var user = 0.0, sys = 0.0, all = 0.0
            for i in 0..<n {
                let a = lastTicks[i], b = ticks[i]
                let u = Double(b.user &- a.user) + Double(b.nice &- a.nice), k = Double(b.sys &- a.sys), idle = Double(b.idle &- a.idle), t = u + k + idle
                user += u; sys += k; all += t; h.cores[i] = t > 0 ? Float((u + k) / t) : 0
            }
            if all > 0 { h.user = Float(user / all * 100); h.sys = Float(sys / all * 100) }
        }
        lastTicks = Array(ticks[0..<n])
        er_load(&h.load)

        // Memory
        er_read_memory(&h.memory)
        if let m = lastMemory, dt > 0 {
            h.swapIn = Float(Double(h.memory.swapins &- m.swapins) / dt); h.swapOut = Float(Double(h.memory.swapouts &- m.swapouts) / dt)
        }
        lastMemory = h.memory

        // Graphics
        // The driver's own load figure starts afresh each time any program asks for it, so two monitors running at
        // once spoil each other's. The chip's record of how long the GPU was awake has no such trouble; the driver
        // is only asked now and then, for memory.
        gpuHw.gpu_active = -1; lock.lock(); let open = countersOpen; lock.unlock()
        let read = open && er_hw_sample(Int32(ER_HW_GPU), &gpuHw) != 0, known = read && gpuHw.gpu_active >= 0, t = er_now_ns()
        if !known || gpuAsked == 0 || t - gpuAsked > 3_900_000_000 { gpuAsked = t; gpuThere = er_gpu_status(&gpuKept) }
        h.gpu = gpuKept; h.gpuPresent = gpuThere || known
        if known { h.gpu.utilization = gpuHw.gpu_active * 100; h.gpuMHz = gpuHw.gpu_mhz }; h.gpuSure = known || (open && gpuThere)
        h.gpuWatts = read ? gpuHw.gpu_watts : -1

        // Storage
        var disks = [er_disk](repeating: er_disk(), count: 32); let nd = Int(er_disks(&disks, 32)); var keepD: [String: er_disk] = [:]
        for d in disks.prefix(nd) {
            let bsd = string(d.bsd); var o = DiskSample(bsd: bsd, name: string(d.name), internal: d.internal, image: d.image, size: d.size)
            if let a = lastDisks[bsd], dt > 0 {
                let ro = Double(d.read_ops &- a.read_ops), wo = Double(d.write_ops &- a.write_ops)
                o.read = Float(Double(d.read_bytes &- a.read_bytes) / dt); o.write = Float(Double(d.write_bytes &- a.write_bytes) / dt)
                o.readOps = Float(ro / dt); o.writeOps = Float(wo / dt)
                if ro + wo > 0 { o.latency = Float((Double(d.read_ns &- a.read_ns) + Double(d.write_ns &- a.write_ns)) / (ro + wo) / 1e6) }
            }
            if !d.image { h.diskRead += o.read; h.diskWrite += o.write; h.diskReadOps += o.readOps; h.diskWriteOps += o.writeOps }
            keepD[bsd] = d; h.disks.append(o)
        }
        lastDisks = keepD

        // Network links. Only the ones that reach the outside are added up, so nothing counts twice.
        var links = [er_interface](repeating: er_interface(), count: 64); let nl = Int(er_interfaces(&links, 64)); var keepL: [String: er_interface] = [:]
        for l in links.prefix(nl) {
            let name = string(l.name); var o = LinkSample(name: name, up: l.up, loopback: l.loopback, rx: l.rx, tx: l.tx)
            if let a = lastLinks[name], dt > 0, l.rx >= a.rx, l.tx >= a.tx { o.inRate = Float(Double(l.rx - a.rx) / dt); o.outRate = Float(Double(l.tx - a.tx) / dt) }
            let w = s.wide[name] ?? SIMD2(o.inRate, o.outRate); o.wideIn = w.x; o.wideOut = w.y
            if o.outside { h.netIn += o.inRate; h.netOut += o.outRate; h.wideIn += w.x; h.wideOut += w.y }
            keepL[name] = l; h.links.append(o)
        }
        lastLinks = keepL

        // Kept fresh by the slow queue
        let cores = Int(s.hw.core_count)
        if cores > 0 {
            h.coreMHz = withUnsafeBytes(of: s.hw.core_mhz) { Array($0.bindMemory(to: Float.self).prefix(cores)) }
            h.coreAwake = withUnsafeBytes(of: s.hw.core_active) { Array($0.bindMemory(to: Float.self).prefix(cores)) }
        }
        h.powerSure = s.powerSure; h.netSure = s.netSure; h.cpuWatts = s.hw.cpu_watts; h.aneWatts = s.hw.ane_watts; h.memRead = s.hw.mem_read_gbs; h.memWrite = s.hw.mem_write_gbs
        h.totalWatts = s.watts; h.heat = s.heat; h.fans = s.fans; h.thermal = s.thermal; h.battery = s.battery; h.volumes = s.volumes
    }
    private var gpuHw = Sampler.unknown, gpuKept = er_gpu(), gpuThere = false, gpuAsked: UInt64 = 0

    // MARK: The slow pass

    private var ran: [Int: UInt64] = [:]
    private var slowHw = Sampler.unknown
    private var netLast: [Int32: er_net_proc] = [:], netLinks: (UInt64, UInt64) = (0, 0), netTime: UInt64 = 0, linkLast: [String: (UInt64, UInt64)] = [:]
    private var connLast: [UInt64: (UInt64, UInt64)] = [:], listTime: UInt64 = 0
    private var kernelNet: (UInt64, UInt64) = (0, 0), unclaimed = SIMD2<Double>(), looks: [SIMD2<Double>] = [], floors: [SIMD2<Double>] = []
    private var netStarted = false

    private func isDue(_ what: Int, every seconds: Double) -> Bool {
        let t = er_continuous_ns()                                      // counted from the last time, so that a quicker pace takes effect at once
        if let d = ran[what], t < d + UInt64(seconds * 1e9) - 200_000_000 { return false }
        ran[what] = t; return true
    }

    private func slowPass() {
        lock.lock(); let wants = needs, p = pace, stop = paused; lock.unlock()
        if stop { return }
        let calm = p >= 3 ? 3.0 : 1.0                                   // in the background everything slows down together
        var groups = 0
        if wants.contains(.power) && isDue(1, every: 2 * calm) { groups |= Int(ER_HW_POWER) }
        if wants.contains(.clocks) && isDue(2, every: 2 * calm) { groups |= Int(ER_HW_CLOCKS) }
        if groups != 0 { Stopwatch.cost("power") { _ = er_hw_sample(Int32(groups), &slowHw) }; let h = slowHw, power = groups & Int(ER_HW_POWER) != 0; lock.lock(); shared.hw = h; if power { shared.powerSure = true }; lock.unlock() }
        if isDue(3, every: 1 * calm) {
            var f = [er_fan](repeating: er_fan(), count: 10); let (w, th, n) = Stopwatch.cost("fans and watts") { (er_smc_float("PSTR"), Int(er_thermal_pressure()), Int(er_fans(&f, 10))) }
            lock.lock(); shared.watts = w; shared.thermal = th; shared.fans = Array(f.prefix(n)); lock.unlock()
        }
        if isDue(4, every: wants.contains(.heat) ? 3 * calm : 30) { let h = Stopwatch.cost("heat") { readHeat() }; lock.lock(); shared.heat = h; lock.unlock() }
        if isDue(5, every: 10) {
            var b = er_battery(); Stopwatch.cost("battery") { _ = er_read_battery(&b) }
            var v = [er_volume](repeating: er_volume(), count: 64); let n = Stopwatch.cost("volumes") { Int(er_volumes(&v, 64)) }
            let list = v.prefix(n).filter { (!$0.hidden || string($0.mount) == "/") && $0.total > 0 }.map { Volume(mount: string($0.mount), device: string($0.device), fs: string($0.fs), total: $0.total, free: $0.free, local: $0.local, readOnly: $0.readonly_) }
            lock.lock(); shared.battery = b; shared.volumes = list; lock.unlock()
        }
        // The counts of a connection add up by themselves, so in the background twice a minute will do.
        if isDue(6, every: netTime == 0 ? 0.6 : wants.contains(.network) || wants.contains(.sockets) ? 2 * calm : 10 * calm) { Stopwatch.cost("network") { readNetwork() } }
    }

    private func readHeat() -> Heat {
        var s = [er_sensor](repeating: er_sensor(), count: 400); let n = Int(er_temperatures(&s, 400)); var h = Heat(); h.count = n
        var cpu: [Float] = [], gpu: [Float] = []
        func top(_ a: inout Float, _ v: Float) { a = a.isNaN ? v : max(a, v) }
        for x in s.prefix(n) {
            let k = string(x.key), v = x.value
            switch k.prefix(2) {
            case "Tp", "Te", "Tm", "Tf": cpu.append(v)
            case "Tg": gpu.append(v)
            case "TH": top(&h.ssd, v)
            case "TB": top(&h.battery, v)
            case "TW": top(&h.wireless, v)
            case "Ta": top(&h.air, v)
            default: if k == "TCHP" { h.charger = v }
            }
        }
        func digest(_ a: [Float]) -> (Float, Float) { a.isEmpty ? (.nan, .nan) : (a.max()!, a.reduce(0, +) / Float(a.count)) }
        (h.cpu, h.cpuMean) = digest(cpu); (h.gpu, h.gpuMean) = digest(gpu)
        return h
    }

    private func readNetwork() {
        er_net_refresh()
        let t = er_now_ns(), secs = netTime == 0 ? 0 : Double(t - netTime) / 1e9; netTime = t
        var s = [er_net_proc](repeating: er_net_proc(), count: 3072); let n = Int(er_net_processes(&s, 3072))
        var use: [Int32: NetUse] = [:], next: [Int32: er_net_proc] = [:], claimedIn = 0.0, claimedOut = 0.0
        for p in s.prefix(n) where p.pid > 0 {
            var u = NetUse(rx: p.rx, tx: p.tx, sockets: p.sockets)
            if secs > 0 {
                let o = netLast[p.pid] ?? er_net_proc()
                @inline(__always) func d(_ a: UInt64, _ b: UInt64) -> Float { a > b ? Float(Double(a - b) / secs) : 0 }
                u.inRate = d(p.rx, o.rx); u.outRate = d(p.tx, o.tx); u.localIn = d(p.local_rx, o.local_rx); u.localOut = d(p.local_tx, o.local_tx)
                claimedIn += Double(u.inRate); claimedOut += Double(u.outRate)
            }
            use[p.pid] = u; next[p.pid] = p
        }
        netLast = next
        // File sharing runs inside the kernel, whose sockets are not listed. Whatever the links carried beyond what
        // processes account for, less packet headers, belongs to it. The two counts are never taken at quite the same
        // moment, so a burst can show in one a look before the other: only bytes still unclaimed after three looks count.
        var links = [er_interface](repeating: er_interface(), count: 64); let nl = Int(er_interfaces(&links, 64)); var rx: UInt64 = 0, tx: UInt64 = 0
        for l in links.prefix(nl) where string(l.name).hasPrefix("en") { rx &+= l.rx &- min(l.rx, 66 &* l.rx_packets); tx &+= l.tx &- min(l.tx, 66 &* l.tx_packets) }
        if secs > 0, rx >= netLinks.0, tx >= netLinks.1 {
            let carried = SIMD2(Double(rx - netLinks.0), Double(tx - netLinks.1)); unclaimed += carried - SIMD2(claimedIn, claimedOut) * secs
            looks.append(unclaimed); if looks.count > 3 { looks.removeFirst() }
            let floor = looks.dropFirst().reduce(looks[0]) { pointwiseMin($0, $1) }, before = floors.dropFirst().reduce(floors.first ?? floor) { pointwiseMax($0, $1) }
            floors.append(floor); if floors.count > 6 { floors.removeFirst() }
            let gain = (floor - before) / secs, least = pointwiseMax(SIMD2(repeating: 20_000), carried / secs * 0.025)      // smaller than the headers can be guessed
            let a = gain.x > least.x ? gain.x : 0, b = gain.y > least.y ? gain.y : 0
            kernelNet.0 += UInt64(a * secs); kernelNet.1 += UInt64(b * secs)
            use[0] = NetUse(rx: kernelNet.0, tx: kernelNet.1, inRate: Float(a), outRate: Float(b))
        }
        netLinks = (rx, tx)
        // The links' rates over this same stretch, so that a program never seems to have moved more than the links did.
        var wide: [String: SIMD2<Float>] = [:]
        for l in links.prefix(nl) { let n = string(l.name); if secs > 0, let a = linkLast[n], l.rx >= a.0, l.tx >= a.1 { wide[n] = SIMD2(Float(Double(l.rx - a.0) / secs), Float(Double(l.tx - a.1) / secs)) }; linkLast[n] = (l.rx, l.tx) }

        // The connections one by one are only needed by somebody looking at them. For the counts beside the pages every ten seconds will do.
        lock.lock(); let looking = needs.contains(.sockets); shared.net = use; shared.wide = wide; if secs > 0 { shared.netSure = true }; lock.unlock()
        let gap = listTime == 0 ? 0 : Double(t - listTime) / 1e9; if !looking && listTime != 0 && gap < 9.5 { return }; listTime = t
        var c = [er_connection](repeating: er_connection(), count: 4096); let nc = Int(er_net_connections(&c, 4096))
        var keep: [UInt64: (UInt64, UInt64)] = [:]; keep.reserveCapacity(nc)
        var list: [Connection] = c.prefix(nc).map { x in
            var o = Connection(id: x.id, pid: x.pid, tcp: x.proto == 6, v6: x.family == 6, local: x.local_only, listening: x.listening, lport: Int(x.lport), rport: Int(x.rport),
                               laddr: string(x.laddr), raddr: string(x.raddr), state: string(x.state), process: string(x.process), rx: x.rx, tx: x.tx, rtt: x.rtt_ms, resent: x.retransmitted)
            if let p = connLast[x.id], gap > 0 { o.inRate = x.rx > p.0 ? Float(Double(x.rx - p.0) / gap) : 0; o.outRate = x.tx > p.1 ? Float(Double(x.tx - p.1) / gap) : 0 }
            keep[x.id] = (x.rx, x.tx); return o
        }
        connLast = keep
        func door(_ c: Connection) -> Int { c.lport << 1 | (c.tcp ? 1 : 0) }
        let doors = Set(list.lazy.filter(\.listening).map(door)); for i in list.indices where !list[i].listening && list[i].rport > 0 && doors.contains(door(list[i])) { list[i].incoming = true }
        lock.lock(); shared.connections = list; shared.connectionsNew = true; lock.unlock()
    }
}
