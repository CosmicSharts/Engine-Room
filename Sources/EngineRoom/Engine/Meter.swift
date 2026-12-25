//  Meter.swift
//  What a piece of work costs: everything that a process with all it starts, an app, whatever is at work in a folder, or the whole
//  Mac uses between two moments.

import EngineC
import Foundation

/// One measurement, finished or still running.
struct Bill: Codable {
    enum Kind: Int, Codable { case mac, app, process, folder }
    struct Part: Codable { var name: String, bundle: String, glyph: String, joules: Double, cpu: Double }
    var id: Int64, kind: Kind, name: String, detail = "", bundle = "", glyph = ""
    /// Where the folder is, when it is about one.
    var place = ""
    /// What the user calls it, to tell one run from another.
    var note = ""
    var from = 0.0, to = 0.0
    /// The part of it during which the Mac was awake and looked at.
    var seen = 0.0
    /// Seconds of processor and graphics time, joules, bytes, and the most memory held at once.
    var cpu = 0.0, gpu = 0.0, joules = 0.0, read = 0.0, written = 0.0, received = 0.0, sent = 0.0, peak = 0.0
    /// Watts over equal steps of time. When there are too many steps, every two become one.
    var trace: [Float] = [], step = 1.0
    /// On the whole Mac: who used the most energy.
    var parts: [Part] = []
    /// Engine Room was closed before the work was over.
    var cut = false
    var seconds: Double { max(0, to - from) }
    var asleep: Double { let s = seconds - seen; return s > 60 ? s : 0 }
    var cores: Double { seen > 0 ? cpu / seen : 0 }
    var watts: Double { seen > 0 ? joules / seen : 0 }
    var title: String { note.isEmpty ? name : note }
    /// "3 h 12 min of processor time, 31 min of graphics, 14.2 Wh, up to 8.1 GB of memory"
    var words: String {
        var l = ["\(Fmt.span(cpu)) of processor time"]; if gpu >= 1 { l.append("\(Fmt.span(gpu)) of graphics") }
        if joules > 0 { l.append(Fmt.energy(joules)) }; if peak > 0 { l.append("up to \(Fmt.memory(UInt64(peak))) of memory") }; return l.joined(separator: ", ")
    }
}

/// Counts for one of them while it runs.
final class Meter {
    /// A process or an app. Nil for the whole Mac, for a folder, and for what has yet to start.
    private(set) var e: Entity?
    private(set) var bill: Bill
    /// It has yet to start, and will be counted from its first moment.
    private(set) var waiting = false
    private let armed = Date().timeIntervalSince1970
    private var idle = 0.0
    private static var lastID: Int64 = 0
    private static func newID() -> Int64 { lastID = max(lastID + 1, Int64(Date().timeIntervalSince1970 * 1000)); return lastID }
    fileprivate(set) var over = false, wanted = false
    private struct Seen { var p: Proc, parent: Int32, cpu: UInt64 = 0, reaped: UInt64 = 0, gpu: UInt64 = 0, energy: UInt64 = 0, read: UInt64 = 0, written: UInt64 = 0, received: UInt64 = 0, sent: UInt64 = 0 }
    private var seen: [Int32: Seen] = [:], owed: [Int32: Double] = [:], primed = false, last = 0.0, room = 0.0, pot = 0.0, parts: [String: Bill.Part] = [:]
    private var exit: DispatchSourceProcess?, end: Double?, everyone = Set<Int32>(), judged = Set<Int32>()
    // Between two looks its own processes are read five times a second, so that hardly anything is lost when one of them ends.
    private static let desk = DispatchQueue(label: "engine.meter", qos: .utility)
    private let lock = NSLock()
    private var pids: [Int32] = [], fine: [Int32: er_usage] = [:], poll: DispatchSourceTimer?
    private func peek(_ only: Int32? = nil) {
        lock.lock(); let l = only.map { [$0] } ?? pids; lock.unlock(); var out: [Int32: er_usage] = [:]; for p in l { var u = er_usage(); if er_usage_of(p, &u) { out[p] = u } }
        lock.lock(); fine.merge(out) { $1 }; lock.unlock()
    }

    init(_ e: Entity?) {
        let id = Meter.newID()
        if let p = e as? Proc { bill = Bill(id: id, kind: .process, name: p.name, detail: p.detail, bundle: p.bundle, glyph: p.glyph) }
        else if let g = e as? AppGroup { bill = g.isFolder ? Bill(id: id, kind: .folder, name: g.name, detail: g.detail, glyph: "folder", place: g.path) : Bill(id: id, kind: .app, name: g.name, detail: g.detail, bundle: g.bundle, glyph: g.glyph) }
        else { bill = Bill(id: id, kind: .mac, name: "The whole Mac", glyph: "laptopcomputer") }
        bill.from = armed; bill.to = armed; follow(e)
    }
    /// For the next run of something that has the name, or the place, of `b`.
    init(next b: Bill) { bill = Bill(id: Meter.newID(), kind: b.kind, name: b.name, detail: b.detail, bundle: b.bundle, glyph: b.glyph, place: b.place); bill.from = armed; bill.to = armed; waiting = true }
    private func follow(_ x: Entity?) {
        if bill.kind == .mac { return }; if bill.kind != .folder { e = x }
        // The kernel says when a process ends, and for a moment still knows all it has used.
        if let p = x as? Proc {
            let s = DispatchSource.makeProcessSource(identifier: p.pid, eventMask: .exit, queue: .global(qos: .userInteractive)), pid = p.pid
            s.setEventHandler { [weak self] in self?.peek(pid); let t = Date().timeIntervalSince1970; DispatchQueue.main.async { self?.end = t } }; s.resume(); exit = s
        }
        let q = DispatchSource.makeTimerSource(queue: Meter.desk); q.schedule(deadline: .now() + 0.2, repeating: 0.2, leeway: .milliseconds(40)); q.setEventHandler { [weak self] in self?.peek() }; q.resume(); poll = q
    }
    deinit { exit?.cancel(); poll?.cancel() }
    private var gone: Bool { bill.kind == .process ? (e as? Proc)?.alive == false : bill.kind == .app && (e as? AppGroup)?.procs.isEmpty ?? false }

    private func spend(_ joules: Double, _ dt: Double) {
        bill.joules += joules; bill.seen += dt; var left = dt; let w = dt > 0 ? joules / dt : 0
        while left > 0 {
            let take = min(left, bill.step - room); pot += w * take; room += take; left -= take
            if room >= bill.step - 1e-6 { bill.trace.append(Float(pot / bill.step)); pot = 0; room = 0; if bill.trace.count >= 480 { bill.trace = stride(from: 0, to: 480, by: 2).map { (bill.trace[$0] + bill.trace[$0 + 1]) / 2 }; bill.step *= 2 } }
        }
    }

    /// The time from one look to the next. The sampler's clock stands still while the Mac sleeps, the calendar's does not. They are read a
    /// moment apart, so a small difference means nothing, and always taking the smaller of the two would lose a little at every look.
    private static func span(_ awake: Double, _ passed: Double) -> Double { passed - awake > 2 ? max(0, awake) : max(0, passed) }

    // MARK: The whole Mac

    /// After every look, from the figures as they were read.
    fileprivate func look(_ h: HostSample, cores: Int) {
        let dt = Meter.span(h.interval, h.epoch - last); defer { last = h.epoch }; if !primed { primed = true; bill.from = h.epoch; bill.to = h.epoch; return }; if dt <= 0 { return }; let m = h.memory
        bill.to = h.epoch; bill.cpu += Double(max(h.cpu, 0)) / 100 * Double(cores) * dt; if h.gpuSure { bill.gpu += Double(max(h.gpu.utilization, 0)) / 100 * dt }
        bill.read += Double(h.diskRead) * dt; bill.written += Double(h.diskWrite) * dt; bill.received += Double(h.netIn) * dt; bill.sent += Double(h.netOut) * dt; bill.peak = max(bill.peak, Double(m.total) - Double(m.free) - Double(m.cached))
        spend(Double(h.totalWatts.isFinite && h.totalWatts > 0 ? h.totalWatts : max(h.cpuWatts, 0) + max(h.gpuWatts, 0)) * dt, dt)
    }
    fileprivate func share(_ groups: [AppGroup], _ dt: Double) {
        for g in groups where g.now.watts > 0 || g.now.cpu > 0 { var p = parts[g.name] ?? Bill.Part(name: g.name, bundle: g.bundle, glyph: g.glyph, joules: 0, cpu: 0); p.joules += Double(g.now.watts) * dt; p.cpu += Double(g.now.cpu) / 100 * dt; parts[g.name] = p }
        bill.parts = Array(parts.values.sorted { $0.joules > $1.joules }.prefix(8))
    }

    // MARK: A process and all it starts, or an app

    private func roots(_ s: Store) -> [Proc] {
        switch bill.kind { case .process: (e as? Proc).map { [$0] } ?? []; case .folder: s.working(in: bill.place); default: (e as? AppGroup)?.procs ?? [] }
    }
    /// Whoever has once belonged to it still does, even when the one who started it has gone.
    private func family(_ roots: [Proc], _ kids: [Int32: [Proc]]) -> [Proc] {
        if bill.kind == .app { return roots }; let since = bill.kind == .process ? roots.first?.started ?? 0 : bill.from
        var out: [Proc] = [], known = Set<Int32>(), next = seen.values.map(\.p) + roots
        func gather() { while let p = next.popLast() { if p.alive, known.insert(p.id).inserted { out.append(p); everyone.insert(p.pid); if p.pid > 1 { next.append(contentsOf: kids[p.pid] ?? []) } } } }
        // One that was let go before anybody saw where it came from is still in the process group of one of them.
        gather(); for p in kids[1] ?? [] where p.isMine && p.started >= since && !known.contains(p.id) && judged.insert(p.id).inserted { if everyone.contains(getpgid(p.pid)) { next.append(p) } }; gather(); return out
    }
    /// Whether what it waits for has come. macOS adds up what a process uses from its start, so nothing of it is missing even when it is noticed a little later.
    private func begin(_ s: Store, _ now: Double) -> Bool {
        let after = armed - 1; var l: [Proc] = [], who: Entity?
        switch bill.kind {
        case .process: if let p = s.list.filter({ $0.alive && !$0.isZombie && $0.started > after && $0.name.caseInsensitiveCompare(bill.name) == .orderedSame }).min(by: { $0.started < $1.started }) { l = [p]; who = p; bill.name = p.name; bill.detail = p.detail; bill.bundle = p.bundle; bill.glyph = p.glyph }
        case .app: if let g = s.groups.first(where: { $0.name == bill.name && !$0.procs.isEmpty && $0.procs.allSatisfy { $0.started > after } }) { l = g.procs; who = g }
        default: l = roots(s)
        }
        guard let from = l.map(\.started).filter({ $0 > after }).min() else { return false }
        waiting = false; primed = true; bill.from = min(from, now); bill.to = bill.from; last = bill.from; follow(who); return true
    }
    private func more(_ a: UInt64, _ b: UInt64) -> Double { a > b ? Double(a - b) : 0 }

    fileprivate func look(_ s: Store, _ dt: Double, _ kids: [Int32: [Proc]], wattsPerCore: Double) {
        let t = s.host.epoch; var dt = dt; if waiting { if !begin(s, t) { return }; dt = max(0, t - last) }
        let all = family(roots(s), kids), ended = gone, whole = bill.kind != .app; dt = Meter.span(dt, t - last); last = t; if !primed { bill.from = t }
        // Nobody at work in the folder: a pause between two steps, or the end of it
        if bill.kind == .folder && all.isEmpty && seen.isEmpty { primed = true; idle += dt; over = idle > 10; return }; if idle > 0 { spend(0, idle); idle = 0 }
        lock.lock(); let fresh = fine; fine = [:]; lock.unlock(); var next: [Int32: Seen] = [:], cpu = 0.0, unseen = 0.0, joules = 0.0, memory = 0.0, left: [Int32: [Seen]] = [:], lost = Set<Int32>()
        // When a process ends, whoever started it takes over its time. So first come those that have gone, children before their
        // parents and each as it was last read, and then only what a parent has taken over beyond that.
        for x in seen.values where !x.p.alive { left[x.parent, default: []].append(x); lost.insert(x.p.pid) }
        // The list is a moment old, and what a parent has taken over is read now. One that has gone in between counts as gone at once, or
        // its time would count twice. Where the parent was read just before it took over, that comes with the next look and is known by then.
        var taken: [Int32: UInt64] = [:], early = Set<Int32>(), soon: [Int32: [Seen]] = [:]
        if whole {
            for p in all where !p.isZombie { var u = er_usage(); if er_usage_of(p.pid, &u) { taken[p.pid] = u.reaped_ns } }
            for p in all where !(bill.kind == .process && p === e) && kill(p.pid, 0) != 0 && errno == ESRCH { early.insert(p.id); if let x = seen[p.id] { soon[p.raw.ppid, default: []].append(x); lost.insert(p.pid) } }
        }
        let due = owed; owed = [:]
        func settle(_ x: Seen, _ hops: Int = 0) -> Double {
            let below = hops > 60 ? 0 : (left[x.p.pid] ?? []).reduce(0.0) { $0 + settle($1, hops + 1) }, u = fresh[x.p.pid], own = max(u?.cpu_ns ?? 0, x.cpu), took = whole ? max(0, more(u?.reaped_ns ?? 0, x.reaped) - below) : 0
            cpu += Double(own - x.cpu); unseen += took; if let u { joules += more(u.energy_nj, x.energy) / 1e9; bill.read += more(u.disk_read, x.read); bill.written += more(u.disk_written, x.written) }
            return Double(own) + Double(x.reaped) + took + below
        }
        for (k, l) in soon where early.contains(where: { seen[$0]?.p.pid == k }) { left[k, default: []] += l; soon[k] = nil }
        for p in all where !early.contains(p.id) {
            if p.isZombie { if let old = seen[p.id] { next[p.id] = old }; continue }
            var now = Seen(p: p, parent: p.raw.ppid, cpu: p.cpuTime, gpu: p.gpuTime, energy: p.raw.energy_nj, read: p.readTotal, written: p.writtenTotal, received: p.inTotal, sent: p.outTotal)
            if whole { now.reaped = taken[p.pid] ?? seen[p.id]?.reaped ?? 0 }
            let was = seen[p.id] ?? (primed && p.started >= bill.from - 0.5 ? Seen(p: p, parent: now.parent) : now); next[p.id] = now; memory += Double(p.memory)
            let just = (soon.removeValue(forKey: p.pid) ?? []).reduce(0.0) { $0 + settle($1) }, known = (left.removeValue(forKey: p.pid) ?? []).reduce(0.0) { $0 + settle($1) } + just + (due[p.pid] ?? 0)
            cpu += more(now.cpu, was.cpu); if whole { let d = more(now.reaped, was.reaped); unseen += max(0, d - known); if just > 0 && d < known { owed[p.pid] = min(just, known - d) } }; bill.gpu += more(now.gpu, was.gpu) / 1e9; joules += more(now.energy, was.energy) / 1e9 + (primed ? Double(p.now.gpuWatts) * dt : 0)
            bill.read += more(now.read, was.read); bill.written += more(now.written, was.written); bill.received += more(now.received, was.received); bill.sent += more(now.sent, was.sent)
        }
        for (k, l) in left where !lost.contains(k) { for x in l { _ = settle(x) } }; for l in soon.values { for x in l { _ = settle(x) } }
        bill.cpu += (cpu + unseen) / 1e9; joules += unseen / 1e9 * wattsPerCore; bill.peak = max(bill.peak, memory); seen = next; lock.lock(); pids = Array(next.values.map(\.p.pid).prefix(300)); lock.unlock()
        let stop = ended ? min(t, max(bill.to, end ?? t - dt / 2)) : t; if primed { spend(joules, max(0, dt - (t - stop))) }; bill.to = max(stop, bill.from); primed = true; over = ended
    }
    fileprivate func finish(cut: Bool = false) -> Bill { exit?.cancel(); exit = nil; poll?.cancel(); poll = nil; bill.cut = cut; if room > bill.step * 0.3 { bill.trace.append(Float(pot / room)) }; return bill }
}

final class Meters {
    static let shared = Meters()
    private(set) var running: [Meter] = []
    /// Finished ones, newest first.
    private(set) var done: [Bill] = []
    private(set) var changes = 0
    private var gap = 0.0
    var all: [Bill] { running.map(\.bill).reversed() + done }
    /// What counts for one of them now. Nothing at all means the whole Mac.
    func of(_ e: Entity?) -> Meter? {
        guard let e else { return running.first { $0.bill.kind == .mac } }; if let g = e as? AppGroup, g.isFolder { return running.first { $0.bill.place == g.path } }; return running.first { $0.e === e }
    }

    func start() { Archive.shared.bills { [weak self] l in guard let s = self else { return }; let have = Set(s.done.map(\.id)); s.done = (s.done + l.filter { !have.contains($0.id) }).sorted { $0.from > $1.from }; s.changes += 1 } }
    @discardableResult func measure(_ e: Entity?) -> Meter { of(e) ?? add(Meter(e)) }
    /// Waits for the next run of something and counts it from its first moment.
    @discardableResult func expect(_ b: Bill) -> Meter { awaited(b) ?? add(Meter(next: b)) }
    func awaited(_ b: Bill) -> Meter? { running.first { $0.waiting && $0.bill.kind == b.kind && $0.bill.place == b.place && $0.bill.name.caseInsensitiveCompare(b.name) == .orderedSame } }
    private func add(_ m: Meter) -> Meter { running.append(m); changes += 1; tend(); AppControl.shared.sampler.now(); return m }
    /// Looks as often and as closely as what is being counted needs, and says so where it shows.
    private func tend() { Store.shared.needsFolders = running.contains { $0.bill.kind == .folder }; AppControl.shared.retune(); Insights.shared.look(force: true); AppControl.shared.shell?.tick() }
    /// Stops at a fresh look, so that nothing up to this moment is missing. If none comes, because looking is paused, it stops with what there is.
    func stop(_ m: Meter) { if m.wanted { return }; m.wanted = true; if m.waiting { running.removeAll { $0 === m }; changes += 1; tend(); return }; AppControl.shared.sampler.now(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.settle(m) } }
    func toggle(_ e: Entity?) { if let m = of(e) { stop(m) } else { measure(e) } }
    private func settle(_ m: Meter, cut: Bool = false) {
        guard let i = running.firstIndex(where: { $0 === m }) else { return }; running.remove(at: i); let b = m.finish(cut: cut); done.insert(b, at: 0); changes += 1; Archive.shared.keep(b); if cut { return }
        var n = Entry(t: b.to, kind: .watched, title: "\(b.name) took \(Fmt.duration(max(b.seconds, 1)))", text: b.words + ".", bundle: b.bundle, glyph: b.glyph); if b.kind == .mac { n.title = "Measured the whole Mac for \(Fmt.duration(max(b.seconds, 1)))" }; n.bill = b.id
        Lookout.shared.add(n); if m.over { Lookout.shared.tell(n); Alerts.shared.send("watch \(b.id)", n.title, n.text, ["page": PageID.measure.rawValue, "about": ""]) }
        tend()
    }
    /// Called after every look, once the store knows it.
    func look(_ t: Tick) {
        gap += t.host.interval; if running.isEmpty { if !t.light { gap = 0 }; return }; let s = Store.shared, h = t.host
        for m in running where m.bill.kind == .mac { m.look(h, cores: s.coreCount) }; if t.light { return }
        let dt = gap; gap = 0; var kids: [Int32: [Proc]] = [:]; if running.contains(where: { $0.bill.kind == .process || $0.bill.kind == .folder }) { for p in s.list { kids[p.raw.ppid, default: []].append(p) } }
        let busy = Double(max(h.cpu, 1)) / 100 * Double(s.coreCount), per = h.cpuWatts.isFinite && h.cpuWatts > 0 ? Double(h.cpuWatts) / max(busy, 0.5) : 0
        for m in running { if m.bill.kind == .mac { m.share(s.groups, dt) } else { m.look(s, dt, kids, wattsPerCore: per) } }
        for m in running where m.over || m.wanted { settle(m) }
    }
    func rename(_ id: Int64, _ note: String) { guard let i = done.firstIndex(where: { $0.id == id }) else { return }; done[i].note = note.trimmingCharacters(in: .whitespacesAndNewlines); changes += 1; Archive.shared.keep(done[i]) }
    func remove(_ ids: [Int64]) { done.removeAll { ids.contains($0.id) }; changes += 1; Archive.shared.drop(ids) }
    /// Engine Room is about to close.
    func close() { for m in running where !m.waiting { settle(m, cut: true) }; running = [] }
    func forget() { running = []; done = []; changes += 1 }
}
