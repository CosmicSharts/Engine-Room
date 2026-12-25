//  Store.swift
//  The live model behind every screen. Main thread only.

import AppKit
import EngineC

/// Something that uses the Mac: one process, or an app with all its helpers.
class Entity {
    private static var nextID: Int32 = 1
    let id: Int32
    var name = "", detail = "", glyph = "terminal", bundle = ""
    var now = Flow(), steady = Flow()
    private var before = Flow(), before2 = Flow(), looks = 0
    var memory: UInt64 = 0, peak: UInt64 = 0
    var cpuTime: UInt64 = 0, gpuTime: UInt64 = 0, readTotal: UInt64 = 0, writtenTotal: UInt64 = 0, inTotal: UInt64 = 0, outTotal: UInt64 = 0
    var threads: Int32 = 0, sockets: Int32 = 0
    var started = 0.0
    var trace = Trace()
    init() { id = Entity.nextID; Entity.nextID += 1 }

    /// Figures on screen are the average of the last three looks, so rows neither flicker nor jump about.
    fileprivate func settle(_ f: Flow) {
        now = f; looks += 1
        let n: Float = looks >= 3 ? 3 : Float(looks)
        steady.v = (f.v + before.v + before2.v) / n
        before2 = before; before = f
        trace.push(f.cpu, Float(memory), f.gpu, f.watts, f.disk, f.net)
    }
    /// How much of its time ran on the fastest cores, in percent. The kernel's own totals for other users' processes get this wrong, so there it is nil.
    var fastShare: Float? { steady.cpu > 0.5 ? 100 * min(1, steady.fast / steady.cpu) : nil }
    func value(_ r: Resource) -> Float {
        switch r {
        case .cpu: steady.cpu
        case .memory: Float(memory)
        case .gpu: steady.gpu
        case .energy: steady.watts
        case .disk: steady.disk
        case .network: steady.net
        }
    }
    static func format(_ r: Resource, _ v: Float) -> String {
        switch r {
        case .cpu: Fmt.percent(Settings.cpuShare(v)) + "%"
        case .memory: Fmt.memory(UInt64(max(v, 0)))
        case .gpu: Fmt.percent(v) + "%"
        case .energy: Fmt.watts(v)
        case .disk, .network: Fmt.rate(v)
        }
    }
}

final class Proc: Entity {
    var raw: er_proc
    var who: Identity
    var group: AppGroup!
    /// The project folder it works in, while somebody looks at processes that way.
    fileprivate(set) var folder: AppGroup?
    fileprivate lazy var spot = Spot(who.place)
    fileprivate(set) var alive = true
    fileprivate var stamp = 0
    var pid: Int32 { raw.pid }
    /// Everything a search looks through.
    private(set) var hay = ""
    /// Counts how often the name was worked out, so an app knows when to describe itself again.
    fileprivate var renamed = 0
    var isStopped: Bool { raw.flags & UInt32(ER_STOPPED) != 0 }
    var isZombie: Bool { raw.flags & UInt32(ER_ZOMBIE) != 0 }
    var isRosetta: Bool { raw.flags & UInt32(ER_ROSETTA) != 0 }
    var isMine: Bool { raw.uid == getuid() }
    var isEstimated: Bool { raw.flags & UInt32(ER_SHARED) != 0 }
    /// Kept off the fast cores by somebody's choice, here or in another program.
    lazy var isSlowed: Bool = isMine && er_is_background(pid) == 1
    fileprivate var isTotalled: Bool { raw.flags & UInt32(ER_COALITION) != 0 }
    override var fastShare: Float? { isTotalled ? nil : super.fastShare }
    init(_ s: ProcSample, _ w: Identity) { raw = s.raw; who = w; super.init(); adopt(w); started = Double(s.raw.start_us) / 1e6 }
    fileprivate func adopt(_ w: Identity) { who = w; name = w.name; detail = w.detail; glyph = w.glyph; bundle = w.icon; renamed += 1; spot = Spot(w.place)
        hay = "\(w.name) \(w.detail) \(w.groupName) \(Proc.telling(w.path)) \(w.user) \(raw.pid) \(Proc.telling(w.folder))".lowercased() }
    /// The parts of a path that say something. Nearly every program lives in a Library, and nobody typing "bra" means that.
    private static func telling(_ p: String) -> String { p.split(separator: "/").filter { !dull.contains($0) }.joined(separator: "/") }
    private static let dull: Set<Substring> = ["System", "Library", "Contents", "MacOS", "Frameworks", "PrivateFrameworks", "Versions", "A", "Current", "Resources", "Helpers", "XPCServices", "CoreServices", "usr", "bin", "sbin", "libexec", "private", "var", "tmp", "Users", "Volumes", "Applications", "Application Support"]
    fileprivate func update(_ s: ProcSample) {
        raw = s.raw
        memory = s.raw.footprint; peak = max(peak, s.raw.peak, memory); cpuTime = s.raw.cpu_ns; gpuTime = max(s.gpuNs, s.raw.gpu_ns)
        readTotal = s.raw.disk_read; writtenTotal = s.raw.disk_written; inTotal = s.netIn; outTotal = s.netOut
        threads = s.raw.threads; sockets = s.sockets
        settle(s.flow)
    }
}

final class AppGroup: Entity {
    let key: String
    var procs: [Proc] = []
    var system = false
    fileprivate var sum = Flow(), emptySince = 0, crew = 0
    init(_ key: String, _ w: Identity) {
        self.key = key; super.init()
        name = w.groupName; glyph = w.glyph; bundle = w.icon; system = key.hasPrefix("sys:") || key == "kernel"
        if system || key.hasPrefix("tool:") { bundle = "" }
    }
    var isFolder: Bool { key.hasPrefix("dir:") }
    var path: String { isFolder ? String(key.dropFirst(4)) : "" }
    fileprivate func empty() { procs.removeAll(keepingCapacity: true); sum = Flow(); memory = 0; cpuTime = 0; gpuTime = 0; readTotal = 0; writtenTotal = 0; inTotal = 0; outTotal = 0; threads = 0; sockets = 0; started = .infinity }
    fileprivate func take(_ p: Proc) {
        procs.append(p); sum.v += p.now.v; memory &+= p.memory; cpuTime &+= p.cpuTime; gpuTime &+= p.gpuTime; readTotal &+= p.readTotal; writtenTotal &+= p.writtenTotal; inTotal &+= p.inTotal; outTotal &+= p.outTotal
        threads += max(p.threads, 0); sockets += p.sockets; if p.started > 0 { started = min(started, p.started) }
    }
    fileprivate func total() { settle(sum); peak = max(peak, memory) }
    /// The process that stands for the whole app: its main one if it is there, else the oldest.
    var lead: Proc? { procs.first { $0.who.kind == .app } ?? procs.min { $0.raw.start_us < $1.raw.start_us } }
    override var fastShare: Float? { procs.contains { $0.isTotalled } ? nil : super.fastShare }
    /// What to say beside the name. Only what holds for all of them, or how many different things they are at.
    fileprivate func describe() {
        var sign = procs.count; for p in procs { sign = (sign &* 31 &+ Int(p.id)) &* 31 &+ p.renamed }; if sign == crew { return }; crew = sign
        if system || procs.isEmpty { detail = ""; return }; if procs.count == 1 { detail = procs[0].detail; return }
        let tool = key.hasPrefix("tool:"); var said: [String] = []
        for p in procs where (tool || p.who.kind == .app) && !p.detail.isEmpty && !said.contains(p.detail) { said.append(p.detail) }
        detail = said.count <= 1 ? said.first ?? "" : said.allSatisfy { $0.hasPrefix("in ") } ? "in \(said.count) folders" : tool ? "" : "\(said[0]) and \(said.count - 1) more"
    }
}

/// Where a process works: the folder nearest to one of the usual places for keeping things, and the one below that.
struct Spot {
    let top: String, below: String
    static let home = NSHomeDirectory()
    private static let shelves = ["Desktop", "Documents", "Downloads", "Developer", "Projects", "Code", "Sites", "src", "Dropbox"].map { home + "/" + $0 }
    init?(_ place: String) {
        if place.isEmpty || place == "/" || place.hasPrefix(Spot.home + "/Library/") || place.contains("/node_modules") || place.contains(".app/") || place.hasSuffix(".app") { return nil }
        var shelf = "", rest: Substring = ""
        if place.hasPrefix("/Volumes/") || place.hasPrefix("/private/tmp/") { let n = place.hasPrefix("/Volumes/") ? 9 : 13; let r = place.dropFirst(n); if n == 9 { let v = r.prefix { $0 != "/" }; shelf = "/Volumes/" + v; rest = r.dropFirst(v.count) } else { shelf = "/private/tmp"; rest = "/" + r } }
        else if place == Spot.home || place.hasPrefix(Spot.home + "/") { shelf = Spot.shelves.first { place == $0 || place.hasPrefix($0 + "/") } ?? Spot.home; rest = place.dropFirst(shelf.count) }
        else if place.hasPrefix("/opt/") || place.hasPrefix("/usr/local") || place.hasPrefix("/Applications") || place.hasPrefix("/private/") || place.hasPrefix("/Library") || place.hasPrefix("/usr") || place.hasPrefix("/bin") || place.hasPrefix("/sbin") { return nil }
        else { rest = Substring(place) }
        let p = rest.split(separator: "/"); top = p.isEmpty ? shelf : shelf + "/" + p[0]; below = p.count > 1 && !p[0].hasPrefix(".") ? String(p[1]) : ""
    }
}

/// A process that has gone, kept for a while so short jobs can still be found.
struct Ended { let name: String, detail: String, group: String, bundle: String, glyph: String, pid: Int32, started: Double, ended: Double, cpu: UInt64, peak: UInt64, disk: UInt64 }

enum Series: Int, CaseIterable {
    case cpu, user, sys, load, gpu, gpuMemory, gpuClock, aneWatts
    case watts, cpuWatts, gpuWatts, restWatts, wired, app, compressed, cached, swap, swapFlow, pressure
    case diskRead, diskWrite, netIn, netOut, heatCPU, heatGPU, heatSSD, fan, memRead, memWrite, superClock, battery
}

final class Store {
    static let shared = Store()
    static let span = 3600

    private(set) var host = HostSample()
    private(set) var procs: [Int32: Proc] = [:]
    private(set) var list: [Proc] = []
    private(set) var groups: [AppGroup] = []
    /// Processor time that belongs to no process on the list: interrupts, and the last moments of programs that have just ended.
    private(set) var untraced: Float = 0
    private var groupByKey: [String: AppGroup] = [:]
    private(set) var connections: [Connection] = []
    private(set) var ended = Ring<Ended?>(400, nil)
    private(set) var ticks = 0
    private(set) var engineCost = 0.0

    let topology: [er_core] = { var c = [er_core](repeating: er_core(), count: 64); let n = Int(er_topology(&c, 64)); return Array(c.prefix(n)) }()
    let chip: String = { var b = [CChar](repeating: 0, count: 128); return er_sysctl_string("machdep.cpu.brand_string", &b, 128) != 0 ? String(cString: b) : "Processor" }()
    /// What macOS calls each kind of core, fastest first.
    let coreNames: [(name: String, count: Int)] = (0..<max(1, Int(er_sysctl_int("hw.nperflevels", 1)))).map { i in
        var b = [CChar](repeating: 0, count: 64); let ok = er_sysctl_string("hw.perflevel\(i).name", &b, 64) != 0
        return (ok ? String(cString: b) : "Cores", Int(er_sysctl_int("hw.perflevel\(i).logicalcpu", 0)))
    }
    let bootEpoch = er_boot_epoch()

    // Histories
    private(set) var time = Ring<Double>(Store.span, 0), epoch = Ring<Double>(Store.span, 0)
    private var series = Series.allCases.map { _ in Ring<Float>(Store.span, .nan) }
    private(set) var coreLoad: [Ring<Float>] = []
    // The three busiest apps for each resource at each look.
    private var whoID = ContiguousArray<Int32>(repeating: 0, count: Store.span * 18), whoValue = ContiguousArray<Float>(repeating: 0, count: Store.span * 18)
    private var whoHead = 0
    private(set) var whoNames: [Int32: (name: String, bundle: String, glyph: String)] = [:]

    var listeners: [() -> Void] = []

    func apply(_ t: Tick) {
        ticks += 1; host = t.host; engineCost = t.cost
        if t.light { record(t.host); host = settled(t.host); listeners.forEach { $0() }; return }
        settle(t.connections)
        var next: [Proc] = []; next.reserveCapacity(t.procs.count)
        for s in t.procs {
            let pid = s.raw.pid; let p: Proc
            if let q = procs[pid], q.raw.start_us == s.raw.start_us {
                p = q; if let w = t.born[pid] { let moved = w.groupKey != p.who.groupKey; p.adopt(w); if moved { p.group = group(for: w) } }
            } else {
                if let q = procs[pid] { bury(q) }
                p = Proc(s, t.born[pid] ?? Identity(name: string(s.raw.comm), groupKey: "tool:" + string(s.raw.comm), groupName: string(s.raw.comm)))
                p.group = group(for: p.who); procs[pid] = p
            }
            p.stamp = ticks; p.update(s); next.append(p)
        }
        for p in list where p.stamp != ticks { bury(p); if procs[p.pid] === p { procs[p.pid] = nil } }
        list = next

        // Add the processes up into apps.
        for g in groups { g.empty() }; for p in next { p.group.take(p) }
        for g in groups { g.total(); if g.procs.count > 0 { g.emptySince = 0 } else if g.emptySince == 0 { g.emptySince = ticks } }
        if groups.contains(where: { $0.emptySince > 0 }) { groups.removeAll { g in if g.emptySince > 0 { groupByKey[g.key] = nil; return true }; return false } }
        for g in groups { g.describe() }; if keeping { gather(next) }
        if whoNames.count > 3000 { let live = Set(groups.map(\.id)).union(whoID); whoNames = whoNames.filter { live.contains($0.key) } }

        record(t.host); host = settled(t.host)
        untraced = max(0, host.cpu * Float(coreCount) - list.reduce(Float(0)) { $0 + $1.steady.cpu })
        listeners.forEach { $0() }
    }

    // MARK: Projects

    /// Processes added up by the folder they work in. Kept up only while somebody looks at them that way or measures one. Goes by names of
    /// folders alone and never opens one.
    private(set) var folders: [AppGroup] = []
    var wantsFolders = false { didSet { keepFolders() } }
    var needsFolders = false { didSet { keepFolders() } }
    private var keeping = false
    private func keepFolders() { let on = wantsFolders || needsFolders; if on == keeping { return }; keeping = on; if on { gather(list) } else { folders = []; folderByPath = [:]; list.forEach { $0.folder = nil } } }
    private var folderByPath: [String: AppGroup] = [:], hubs = Set<String>()
    /// Everybody at work in a folder, however finely the list divides it just now.
    func working(in place: String) -> [Proc] { list.filter { p in guard let s = p.spot else { return false }; return s.top == place || (!s.below.isEmpty && place.hasPrefix(s.top + "/") && s.top + "/" + s.below == place) } }
    private func gather(_ l: [Proc]) {
        // Some folders only hold projects. Once several things inside one are at work, it is looked through.
        var inside: [String: Set<String>] = [:], direct = Set<String>()
        for p in l { guard let s = p.spot else { continue }; if s.below.isEmpty { direct.insert(s.top) } else { inside[s.top, default: []].insert(s.below) } }
        for (t, k) in inside where k.count >= 3 || (k.count == 2 && !direct.contains(t)) { hubs.insert(t) }
        for g in folders { g.empty() }
        for p in l {
            guard let s = p.spot else { p.folder = nil; continue }; let path = !s.below.isEmpty && hubs.contains(s.top) ? s.top + "/" + s.below : s.top
            let g = folderByPath[path] ?? { let n = (path as NSString).lastPathComponent, g = AppGroup("dir:" + path, Identity(groupName: path == Spot.home ? "Home folder" : n, glyph: "folder")); g.detail = path == Spot.home ? "" : ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath; folderByPath[path] = g; folders.append(g); return g }()
            p.folder = g; g.take(p)
        }
        for g in folders { if g.trace.count == 0, !g.procs.isEmpty { g.trace = Trace(cpuOf: g.procs.map(\.trace)) }; g.total() }
        if folders.contains(where: \.procs.isEmpty) { folders.removeAll { g in if g.procs.isEmpty { folderByPath[g.path] = nil; return true }; return false } }
    }

    /// Rows are averages over three looks. The headline figures get the same treatment, so that totals and rows agree.
    private var recent: [[Float]] = [], drives = Trio(), links = Trio()
    /// The same for things that come and go, such as drives and network links.
    /// What each connection is moving, averaged over the last three looks like every other figure, so the two agree.
    private func settle(_ fresh: [Connection]?) {
        if let c = fresh { connections = c; moving = c.reduce(into: [:]) { if $1.inRate + $1.outRate > 0 { $0[$1.id] = SIMD2($1.inRate, $1.outRate) } } }
        moved.append(moving); if moved.count > 3 { moved.removeFirst() }
        if moved.allSatisfy(\.isEmpty) { return }; let n = Float(moved.count)
        for i in connections.indices { let id = connections[i].id; var sum = SIMD2<Float>(); for m in moved { if let v = m[id] { sum += v } }; connections[i].inRate = sum.x / n; connections[i].outRate = sum.y / n }
    }
    private var moving: [UInt64: SIMD2<Float>] = [:], moved: [[UInt64: SIMD2<Float>]] = []
    private struct Trio {
        var looks: [[String: SIMD4<Float>]] = []
        mutating func mean(_ now: [(String, SIMD4<Float>)]) -> [String: SIMD4<Float>] {
            looks.append(Dictionary(now, uniquingKeysWith: { a, _ in a })); if looks.count > 3 { looks.removeFirst() }
            return looks.last!.reduce(into: [:]) { out, e in var sum = SIMD4<Float>(), n: Float = 0; for l in looks { if let v = l[e.key] { sum += v; n += 1 } }; out[e.key] = sum / n }
        }
    }
    private func settled(_ h: HostSample) -> HostSample {
        let v = [h.user, h.sys, h.gpuSure ? h.gpu.utilization : -1, h.totalWatts, h.cpuWatts, h.gpuWatts, h.memRead, h.memWrite, h.diskRead, h.diskWrite, h.wideIn, h.wideOut, h.swapIn, h.swapOut, h.diskReadOps, h.diskWriteOps, h.aneWatts]
        recent.append(v); if recent.count > 3 { recent.removeFirst() }
        func mean(_ i: Int) -> Float { guard v[i].isFinite, v[i] >= 0 else { return v[i] }; var sum: Float = 0, n: Float = 0; for r in recent where r[i].isFinite && r[i] >= 0 { sum += r[i]; n += 1 }; return sum / n }
        var o = h; o.user = mean(0); o.sys = mean(1); if h.gpuSure { o.gpu.utilization = mean(2) }; o.totalWatts = mean(3); o.cpuWatts = mean(4); o.gpuWatts = mean(5); o.memRead = mean(6); o.memWrite = mean(7)
        let d = drives.mean(h.disks.map { ($0.bsd, SIMD4($0.read, $0.write, $0.readOps, $0.writeOps)) }), l = links.mean(h.links.map { ($0.name, SIMD4($0.wideIn, $0.wideOut, 0, 0)) })
        for i in o.disks.indices { if let v = d[o.disks[i].bsd] { o.disks[i].read = v.x; o.disks[i].write = v.y; o.disks[i].readOps = v.z; o.disks[i].writeOps = v.w } }
        for i in o.links.indices { if let v = l[o.links[i].name] { o.links[i].inRate = v.x; o.links[i].outRate = v.y } }
        o.diskRead = mean(8); o.diskWrite = mean(9); o.netIn = mean(10); o.netOut = mean(11); o.swapIn = mean(12); o.swapOut = mean(13); o.diskReadOps = mean(14); o.diskWriteOps = mean(15); o.aneWatts = mean(16); return o
    }

    private func bury(_ p: Proc) {
        p.alive = false
        let end = max(p.started, host.epoch - Double(min(host.interval, 5)) / 2)               // some time between the last look and this one
        Lookout.shared.ended(p, end)
        if end - p.started > 0.5 || p.cpuTime > 200_000_000 {
            ended.push(Ended(name: p.name, detail: p.detail, group: p.group?.name ?? "", bundle: p.bundle, glyph: p.glyph, pid: p.pid, started: p.started, ended: end, cpu: p.cpuTime, peak: p.peak, disk: p.readTotal &+ p.writtenTotal))
        }
    }

    private func group(for w: Identity) -> AppGroup {
        if let g = groupByKey[w.groupKey] { return g }
        let g = AppGroup(w.groupKey, w); groupByKey[w.groupKey] = g; groups.append(g); whoNames[g.id] = (g.name, g.bundle, g.glyph); return g
    }

    private func record(_ h: HostSample) {
        time.push(h.time); epoch.push(h.epoch)
        func put(_ s: Series, _ v: Float) { series[s.rawValue].push(v >= 0 ? v : .nan) }        // below zero means there was no reading
        let m = h.memory, fan = h.fans.map(\.rpm).max() ?? .nan
        put(.cpu, h.cpu); put(.user, h.user); put(.sys, h.sys); put(.load, Float(h.load[0]))
        put(.gpu, h.gpuSure ? h.gpu.utilization : .nan); put(.gpuMemory, Float(h.gpu.in_use)); put(.gpuClock, h.gpuMHz); put(.aneWatts, h.aneWatts)
        put(.watts, h.totalWatts); put(.cpuWatts, h.cpuWatts); put(.gpuWatts, h.gpuWatts); put(.restWatts, h.totalWatts.isFinite && h.powerSure ? max(0, h.totalWatts - max(h.cpuWatts, 0) - max(h.gpuWatts, 0)) : .nan)
        put(.wired, Float(m.wired)); put(.app, Float(m.app)); put(.compressed, Float(m.compressed)); put(.cached, Float(m.cached))
        put(.swap, Float(m.swap_used)); put(.swapFlow, h.swapIn + h.swapOut); put(.pressure, Float(100 - m.available_percent))
        put(.diskRead, h.diskRead); put(.diskWrite, h.diskWrite); put(.netIn, h.netIn); put(.netOut, h.netOut)
        put(.heatCPU, h.heat.cpu); put(.heatGPU, h.heat.gpu); put(.heatSSD, h.heat.ssd); put(.fan, fan)
        put(.memRead, h.memRead); put(.memWrite, h.memWrite); put(.superClock, h.coreMHz.max() ?? .nan); put(.battery, Float(h.battery.percent))
        if coreLoad.count != h.cores.count { coreLoad = h.cores.map { _ in Ring<Float>(600, 0) } }
        for i in 0..<h.cores.count { coreLoad[i].push(h.cores[i]) }

        whoHead = whoHead + 1 == Store.span ? 0 : whoHead + 1
        let base = whoHead * 18
        for i in 0..<18 { whoID[base + i] = 0; whoValue[base + i] = 0 }
        for g in groups {
            for r in Resource.allCases {
                let v = r == .memory ? Float(g.memory) : r == .cpu ? g.now.cpu : r == .gpu ? g.now.gpu : r == .energy ? g.now.watts : r == .disk ? g.now.disk : g.now.net
                let at = base + r.rawValue * 3
                if v <= whoValue[at + 2] { continue }
                var k = 2
                while k > 0 && v > whoValue[at + k - 1] { whoValue[at + k] = whoValue[at + k - 1]; whoID[at + k] = whoID[at + k - 1]; k -= 1 }
                whoValue[at + k] = v; whoID[at + k] = g.id
            }
        }
    }

    // MARK: Reading histories

    func history(_ s: Series) -> Ring<Float> { series[s.rawValue] }
    @inline(__always) func at(_ s: Series, _ back: Int) -> Float { series[s.rawValue][back] }
    /// Who was busiest, `back` looks ago.
    func who(_ r: Resource, _ back: Int) -> [(name: String, bundle: String, glyph: String, value: Float)] {
        guard back < time.count else { return [] }
        var i = whoHead - back; if i < 0 { i += Store.span }
        return (0..<3).compactMap { k in
            let at = i * 18 + r.rawValue * 3 + k
            guard whoID[at] != 0, whoValue[at] > 0, let n = whoNames[whoID[at]] else { return nil }
            return (n.name, n.bundle, n.glyph, whoValue[at])
        }
    }
    /// How many looks ago a moment was.
    func back(at t: Double) -> Int {
        var lo = 0, hi = max(0, time.count - 1)
        while lo < hi { let mid = (lo + hi) / 2; if time[mid] <= t { hi = mid } else { lo = mid + 1 } }
        return lo
    }
    /// The biggest users of something, apps first and foremost.
    func top(_ r: Resource, _ n: Int) -> [AppGroup] {
        var best: [AppGroup] = []; best.reserveCapacity(n + 1)
        for g in groups {
            let v = g.value(r); if v <= 0 { continue }
            if best.count == n, v <= best[n - 1].value(r) { continue }
            let i = best.firstIndex { $0.value(r) < v } ?? best.count
            best.insert(g, at: i); if best.count > n { best.removeLast() }
        }
        return best
    }
    var coreCount: Int { max(host.cores.count, 1) }
    /// Physical index of the cores, grouped by cluster in the order macOS lists them.
    lazy var clusters: [(name: String, type: Character, cores: [Int])] = {
        var out: [(String, Character, [Int])] = []
        for c in topology.sorted(by: { ($0.cluster, $0.slot) < ($1.cluster, $1.slot) }) {
            let ch = Character(UnicodeScalar(UInt8(bitPattern: c.type)))
            if let i = out.lastIndex(where: { $0.1 == ch }) { out[i].2.append(Int(c.index)) } else { out.append(("", ch, [Int(c.index)])) }
        }
        // Fastest first, matched by how many cores each level has.
        var left = coreNames
        out = out.map { o in if let i = left.firstIndex(where: { $0.count == o.2.count }) { let n = left.remove(at: i).name; return (n, o.1, o.2) }; return (o.1 == "E" ? "Efficiency" : "Performance", o.1, o.2) }
        let order = coreNames.map(\.name)
        return out.sorted { (order.firstIndex(of: $0.0) ?? 9) < (order.firstIndex(of: $1.0) ?? 9) }.map { (name: $0.0, type: $0.1, cores: $0.2) }
    }()
}
