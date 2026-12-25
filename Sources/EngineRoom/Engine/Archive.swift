//  Archive.swift
//  One line a minute, kept on disk for a month: averages, peaks and who was behind them.
//  About 350 bytes a minute, so a month takes some 15 MB.

import Foundation
import SQLite3

struct Minute {
    var t = 0                                  // epoch seconds, on the minute
    var seconds: Float = 0                     // how much of the minute was seen
    var mean = [Float](repeating: 0, count: 6), peak = [Float](repeating: 0, count: 6)      // by Resource: % of the Mac, bytes, %, watts, bytes/s, bytes/s
    var swap: Float = 0, pressure: Float = 0, heat: Float = 0, battery: Float = 0
    var top: [[(id: Int32, value: Float)]] = Array(repeating: [], count: 6)
}

final class Archive {
    static let shared = Archive()
    static let depth = 5
    private let queue = DispatchQueue(label: "engine.archive", qos: .utility)
    private var db: OpaquePointer?, insert: OpaquePointer?
    private var ids: [String: Int32] = [:]
    private(set) var names: [Int32: (name: String, bundle: String, glyph: String)] = [:]
    private(set) var path = ""
    private(set) var isOpen = false
    // The minute being gathered
    private var minute = 0, seen: Float = 0, sums = [Float](repeating: 0, count: 6), peaks = [Float](repeating: 0, count: 6), extras = [Float](repeating: 0, count: 4), extraTime = [Float](repeating: 0, count: 4)
    private var apps: [String: (g: AppGroup, v: SIMD8<Float>)] = [:]

    func open(_ p: String? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Engine Room")
        if p == nil { try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true) }; path = p ?? base.appendingPathComponent("history.sqlite").path
        queue.sync {
            guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { sqlite3_close(db); db = nil; return }
            sqlite3_busy_timeout(db, 2000)
            for s in ["PRAGMA journal_mode=WAL", "PRAGMA synchronous=NORMAL", "CREATE TABLE IF NOT EXISTS name(id INTEGER PRIMARY KEY, name TEXT UNIQUE, bundle TEXT, glyph TEXT)", "CREATE TABLE IF NOT EXISTS minute(t INTEGER PRIMARY KEY, data BLOB)", "CREATE TABLE IF NOT EXISTS entry(id INTEGER PRIMARY KEY, t REAL, until REAL, kind INTEGER, title TEXT, text TEXT, bundle TEXT, glyph TEXT, file TEXT)", "CREATE TABLE IF NOT EXISTS bill(id INTEGER PRIMARY KEY, data BLOB)"] { sqlite3_exec(db, s, nil, nil, nil) }
            for t in ["minute", "entry"] { sqlite3_exec(db, "DELETE FROM \(t) WHERE t < \(Int(Date().timeIntervalSince1970) - Settings.historyDays * 86400)", nil, nil, nil) }
            var q: OpaquePointer?; if sqlite3_prepare_v2(db, "SELECT id, name, bundle, glyph FROM name", -1, &q, nil) == SQLITE_OK { while sqlite3_step(q) == SQLITE_ROW { let i = sqlite3_column_int(q, 0), n = Archive.text(q, 1); ids[n] = i; names[i] = (n, Archive.text(q, 2), Archive.text(q, 3)) } }; sqlite3_finalize(q)
            isOpen = sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO minute(t, data) VALUES(?, ?)", -1, &insert, nil) == SQLITE_OK
        }
    }
    private static func text(_ q: OpaquePointer?, _ i: Int32) -> String { sqlite3_column_text(q, i).map { String(cString: $0) } ?? "" }

    /// Called after every look at the Mac, on the main thread.
    func add(_ s: Store) {
        guard Settings.history, isOpen else { return }; let h = s.host, m = Int(h.epoch / 60) * 60, dt = Float(clamp(h.interval, 0, 15)); if dt <= 0 { return }
        if minute != 0 && m != minute { flush() }; minute = m; seen += dt
        let v: [Float] = [h.cpu, Float(h.memory.total) - Float(h.memory.free) - Float(h.memory.cached), h.gpu.utilization, h.totalWatts.isFinite ? h.totalWatts : max(h.cpuWatts, 0) + max(h.gpuWatts, 0), h.diskRead + h.diskWrite, h.netIn + h.netOut]
        for i in 0..<6 where v[i].isFinite { sums[i] += v[i] * dt; peaks[i] = max(peaks[i], v[i]) }
        for (i, x) in [Float(h.memory.swap_used), Float(100 - h.memory.available_percent), h.heat.cpu, h.battery.present ? Float(h.battery.percent) : .nan].enumerated() where x.isFinite { extras[i] += x * dt; extraTime[i] += dt }
        for g in s.groups { let f = g.now, w = SIMD8<Float>(f.cpu, Float(g.memory), f.gpu, f.watts, f.disk, f.net, 0, 0) * dt; if let old = apps[g.name] { apps[g.name] = (g, old.v + w) } else { apps[g.name] = (g, w) } }
    }
    func flush(wait: Bool = false) {
        guard minute != 0, seen > 0.5 else { return }
        var r = Minute(); r.t = minute; r.seconds = min(seen, 60); for i in 0..<6 { r.mean[i] = sums[i] / seen; r.peak[i] = peaks[i] }
        func ex(_ i: Int) -> Float { extraTime[i] > 0 ? extras[i] / extraTime[i] : 0 }; r.swap = ex(0); r.pressure = ex(1); r.heat = ex(2); r.battery = ex(3)
        var fresh: [(Int32, String, String, String)] = []
        for i in 0..<6 { for (n, a) in apps.filter({ $0.value.v[i] > 0 }).sorted(by: { $0.value.v[i] > $1.value.v[i] }).prefix(Archive.depth) {
            let id: Int32; if let k = ids[n] { id = k } else { id = (ids.values.max() ?? 0) + 1; ids[n] = id; names[id] = (n, a.g.bundle, a.g.glyph); fresh.append((id, n, a.g.bundle, a.g.glyph)) }; r.top[i].append((id, a.v[i] / seen)) } }
        let data = Archive.pack(r), t = minute; minute = 0; seen = 0; sums = .init(repeating: 0, count: 6); peaks = sums; extras = .init(repeating: 0, count: 4); extraTime = extras; apps.removeAll(keepingCapacity: true)
        let work = { [self] in
            guard let db else { return }; sqlite3_exec(db, "BEGIN", nil, nil, nil); let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for f in fresh { var q: OpaquePointer?; if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO name VALUES(?,?,?,?)", -1, &q, nil) == SQLITE_OK { sqlite3_bind_int(q, 1, f.0); sqlite3_bind_text(q, 2, f.1, -1, copy); sqlite3_bind_text(q, 3, f.2, -1, copy); sqlite3_bind_text(q, 4, f.3, -1, copy); sqlite3_step(q) }; sqlite3_finalize(q) }
            sqlite3_reset(insert); sqlite3_bind_int64(insert, 1, Int64(t)); _ = data.withUnsafeBytes { sqlite3_bind_blob(insert, 2, $0.baseAddress, Int32($0.count), copy) }; sqlite3_step(insert)
            if t % 3600 == 0 { sqlite3_exec(db, "DELETE FROM minute WHERE t < \(t - Settings.historyDays * 86400)", nil, nil, nil) }
            sqlite3_exec(db, "COMMIT", nil, nil, nil)
        }
        if wait { queue.sync(execute: work) } else { queue.async(execute: work) }
    }
    /// Removes everything recorded so far.
    func clear() { Lookout.shared.forget(); queue.async { [self] in sqlite3_exec(db, "DELETE FROM minute", nil, nil, nil); sqlite3_exec(db, "DELETE FROM entry", nil, nil, nil); sqlite3_exec(db, "VACUUM", nil, nil, nil) } }

    // MARK: Measurements, kept until somebody removes them

    func keep(_ b: Bill) {
        guard Settings.history, isOpen, let d = try? JSONEncoder().encode(b) else { return }
        queue.sync { var q: OpaquePointer?; defer { sqlite3_finalize(q) }; guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO bill VALUES(?,?)", -1, &q, nil) == SQLITE_OK else { return }
            sqlite3_bind_int64(q, 1, b.id); _ = d.withUnsafeBytes { sqlite3_bind_blob(q, 2, $0.baseAddress, Int32($0.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }; sqlite3_step(q) }
    }
    func drop(_ ids: [Int64]) { queue.async { [self] in for i in ids { sqlite3_exec(db, "DELETE FROM bill WHERE id = \(i)", nil, nil, nil) } } }
    func bills(_ done: @escaping ([Bill]) -> Void) {
        queue.async { [self] in
            var q: OpaquePointer?, out: [Bill] = []; if sqlite3_prepare_v2(db, "SELECT data FROM bill ORDER BY id DESC LIMIT 2000", -1, &q, nil) == SQLITE_OK { while sqlite3_step(q) == SQLITE_ROW { if let p = sqlite3_column_blob(q, 0), let b = try? JSONDecoder().decode(Bill.self, from: Data(bytes: p, count: Int(sqlite3_column_bytes(q, 0)))) { out.append(b) } } }
            sqlite3_finalize(q); DispatchQueue.main.async { done(out) }
        }
    }

    // MARK: The log

    /// Writes a line, or writes it again when it has grown.
    func note(_ e: Entry) {
        guard Settings.history, isOpen else { return }
        queue.async { [self] in
            var q: OpaquePointer?; let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self); defer { sqlite3_finalize(q) }
            guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO entry VALUES(?,?,?,?,?,?,?,?,?)", -1, &q, nil) == SQLITE_OK else { return }
            sqlite3_bind_int64(q, 1, e.id); sqlite3_bind_double(q, 2, e.t); sqlite3_bind_double(q, 3, e.until); sqlite3_bind_int(q, 4, Int32(e.kind.rawValue)); for (i, s) in [e.title, e.text, e.bundle, e.glyph, e.file].enumerated() { sqlite3_bind_text(q, Int32(5 + i), s, -1, copy) }; sqlite3_step(q)
        }
    }
    /// The latest thousand lines, handed over on the main thread.
    func entries(_ done: @escaping ([Entry]) -> Void) {
        queue.async { [self] in
            var q: OpaquePointer?, out: [Entry] = []
            if sqlite3_prepare_v2(db, "SELECT t, until, kind, title, text, bundle, glyph, file FROM entry ORDER BY t DESC LIMIT 1000", -1, &q, nil) == SQLITE_OK {
                while sqlite3_step(q) == SQLITE_ROW { if let k = Entry.Kind(rawValue: Int(sqlite3_column_int(q, 2))) { out.append(Entry(t: sqlite3_column_double(q, 0), until: sqlite3_column_double(q, 1), kind: k, title: Archive.text(q, 3), text: Archive.text(q, 4), bundle: Archive.text(q, 5), glyph: Archive.text(q, 6), file: Archive.text(q, 7))) } }
            }
            sqlite3_finalize(q); DispatchQueue.main.async { done(out) }
        }
    }

    // Floats in a fixed order: seconds, 6 means, 6 peaks, 4 extras, then 6 × 5 pairs of app and value.
    private static let floats = 17 + 6 * depth * 2
    static func pack(_ m: Minute) -> Data {
        var f = [Float]([m.seconds]) + m.mean + m.peak + [m.swap, m.pressure, m.heat, m.battery]; f.reserveCapacity(floats)
        for i in 0..<6 { for k in 0..<depth { if k < m.top[i].count { f.append(Float(bitPattern: UInt32(bitPattern: m.top[i][k].id))); f.append(m.top[i][k].value) } else { f.append(0); f.append(0) } } }
        return f.withUnsafeBytes { Data($0) }
    }
    static func unpack(_ t: Int, _ p: UnsafeRawPointer, _ bytes: Int) -> Minute? {
        guard bytes == floats * 4 else { return nil }; func at(_ i: Int) -> Float { p.loadUnaligned(fromByteOffset: i * 4, as: Float.self) }
        var m = Minute(); m.t = t; m.seconds = at(0); for i in 0..<6 { m.mean[i] = at(1 + i); m.peak[i] = at(7 + i) }; m.swap = at(13); m.pressure = at(14); m.heat = at(15); m.battery = at(16)
        for i in 0..<6 { for k in 0..<depth { let j = 17 + (i * depth + k) * 2, id = Int32(bitPattern: at(j).bitPattern); if id != 0 { m.top[i].append((id, at(j + 1))) } } }
        return m
    }

    /// What one app used over a stretch of time, from the minutes in which it was among the five busiest.
    struct Past { var from = 0, to = 0, width = 60, means: [[Float]] = [], peaks = [Float](repeating: 0, count: 6), seconds = [Double](repeating: 0, count: 6), sums = [Double](repeating: 0, count: 6), since: Int? }
    func past(_ name: String, last span: Int, slots n: Int, _ done: @escaping (Past) -> Void) {
        queue.async { [self] in
            let width = span / n, to = Int(Date().timeIntervalSince1970) / width * width + width; var out = Past(); out.from = to - span; out.to = to; out.width = width; out.means = Array(repeating: .init(repeating: .nan, count: n), count: 6)
            var q: OpaquePointer?, id: Int32 = 0, sum = Array(repeating: [Double](repeating: 0, count: n), count: 6), secs = sum
            if sqlite3_prepare_v2(db, "SELECT id FROM name WHERE name = ?", -1, &q, nil) == SQLITE_OK { sqlite3_bind_text(q, 1, name, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)); if sqlite3_step(q) == SQLITE_ROW { id = sqlite3_column_int(q, 0) } }; sqlite3_finalize(q); q = nil
            if sqlite3_prepare_v2(db, "SELECT min(t) FROM minute", -1, &q, nil) == SQLITE_OK, sqlite3_step(q) == SQLITE_ROW, sqlite3_column_type(q, 0) != SQLITE_NULL { let t = Int(sqlite3_column_int64(q, 0)); if t > out.from { out.since = t } }; sqlite3_finalize(q); q = nil
            if id != 0, sqlite3_prepare_v2(db, "SELECT t, data FROM minute WHERE t >= ? AND t < ?", -1, &q, nil) == SQLITE_OK {
                sqlite3_bind_int64(q, 1, Int64(out.from)); sqlite3_bind_int64(q, 2, Int64(to))
                while sqlite3_step(q) == SQLITE_ROW {
                    guard let b = sqlite3_column_blob(q, 1), let m = Archive.unpack(Int(sqlite3_column_int64(q, 0)), b, Int(sqlite3_column_bytes(q, 1))) else { continue }; let k = clamp((m.t - out.from) / width, 0, n - 1)
                    for r in 0..<6 { for x in m.top[r] where x.id == id { sum[r][k] += Double(x.value * m.seconds); secs[r][k] += Double(m.seconds); out.peaks[r] = max(out.peaks[r], x.value); out.seconds[r] += Double(m.seconds); out.sums[r] += Double(x.value * m.seconds) } }
                }
            }
            sqlite3_finalize(q); for r in 0..<6 { for k in 0..<n where secs[r][k] > 0 { out.means[r][k] = Float(sum[r][k] / secs[r][k]) } }
            DispatchQueue.main.async { done(out) }
        }
    }

    /// One bar of the history chart: several minutes folded together.
    struct Slot { var t = 0, seconds: Float = 0, mean: Float = 0, peak: Float = 0, top: [(id: Int32, value: Float)] = [] }
    /// `since` is when the records begin, if that is later than the stretch asked for.
    struct Answer { var from = 0, to = 0, width = 60, slots: [Slot] = [], totals: [(id: Int32, sum: Double, seconds: Double)] = [], seconds = 0.0, since: Int? }
    private static let widths = [1, 2, 5, 10, 15, 30, 60, 120, 180, 240].map { $0 * 60 }
    func ask(_ r: Resource, last span: Int, slots n: Int, _ done: @escaping (Answer) -> Void) {
        queue.async { [self] in
            let to = Int(Date().timeIntervalSince1970) / 60 * 60 + 60; var from = to - span, out = Answer(), slot: [Int: (Slot, [Int32: Float])] = [:], total: [Int32: (Double, Double)] = [:], q: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT min(t) FROM minute WHERE t >= ?", -1, &q, nil) == SQLITE_OK {
                sqlite3_bind_int64(q, 1, Int64(from)); if sqlite3_step(q) == SQLITE_ROW, sqlite3_column_type(q, 0) != SQLITE_NULL { let t = Int(sqlite3_column_int64(q, 0)); if t > from + 600 { out.since = t; from = min(t, to - 3600) } }
            }
            sqlite3_finalize(q); q = nil
            // Bars sit on whole clock times, so they keep their values as the minutes pass.
            let width = Archive.widths.first { (to - from) / $0 <= n } ?? 14400; from = from / width * width; out.from = from; out.to = to; out.width = width
            if sqlite3_prepare_v2(db, "SELECT t, data FROM minute WHERE t >= ? AND t < ? ORDER BY t", -1, &q, nil) == SQLITE_OK {
                sqlite3_bind_int64(q, 1, Int64(from)); sqlite3_bind_int64(q, 2, Int64(to)); let i = r.rawValue
                while sqlite3_step(q) == SQLITE_ROW {
                    guard let b = sqlite3_column_blob(q, 1), let m = Archive.unpack(Int(sqlite3_column_int64(q, 0)), b, Int(sqlite3_column_bytes(q, 1))) else { continue }
                    let k = (m.t - from) / width; var (s, a) = slot[k] ?? (Slot(t: from + k * width), [:]); s.seconds += m.seconds; s.mean += m.mean[i] * m.seconds; s.peak = max(s.peak, m.peak[i])
                    for x in m.top[i] { a[x.id, default: 0] += x.value * m.seconds; let o = total[x.id] ?? (0, 0); total[x.id] = (o.0 + Double(x.value * m.seconds), o.1 + Double(m.seconds)) }
                    slot[k] = (s, a); out.seconds += Double(m.seconds)
                }
            }
            sqlite3_finalize(q)
            out.slots = slot.keys.sorted().map { k in var (s, a) = slot[k]!; s.mean /= max(s.seconds, 1); s.top = a.sorted { $0.value > $1.value }.prefix(3).map { ($0.key, $0.value / max(s.seconds, 1)) }; return s }
            out.totals = total.map { ($0.key, $0.value.0, $0.value.1) }.sorted { $0.1 > $1.1 }
            DispatchQueue.main.async { done(out) }
        }
    }
}
