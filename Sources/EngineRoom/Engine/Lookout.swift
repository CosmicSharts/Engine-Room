//  Lookout.swift
//  Waits for what the user asked about, and keeps the log: what opened, ended, crashed, ran hot or ran out, and for how long.

import AppKit
import IOKit.pwr_mgt

/// One line of the log.
struct Entry {
    enum Kind: Int { case opened = 1, ended, finished, crashed, watched, heat, memory, busy, disk, network, power, sleep, silent }
    var t: Double, until = 0.0, kind: Kind, title: String, text = "", bundle = "", glyph = "", file = ""
    /// The measurement it is about, if it is about one.
    var bill: Int64 = 0
    var id: Int64 { Int64(t * 100) &* 64 &+ Int64(kind.rawValue) &+ Int64(title.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 3 }) &* 16 }
    var span: Double { max(0, until - t) }
}

/// Something the user asked to be told about.
final class Watch {
    enum Kind { case ends, quiet, awake }
    let e: Entity, kind: Kind, name: String, began: Double
    fileprivate var worked = 0.0, calm = 0.0
    fileprivate init(_ e: Entity, _ k: Kind, _ t: Double) { self.e = e; kind = k; name = e.name; began = t }
    fileprivate var gone: Bool { (e as? Proc).map { !$0.alive } ?? (e as? AppGroup).map(\.procs.isEmpty) ?? true }
    fileprivate var busy: Bool { e.steady.cpu > 4 || e.steady.gpu > 2 || e.steady.disk > 400_000 }
}

final class Lookout {
    static let shared = Lookout()
    private(set) var watches: [Watch] = []
    /// What came true and has not been cleared away yet.
    private(set) var news: [Entry] = []
    /// The latest lines, newest first.
    private(set) var log: [Entry] = []
    private(set) var changes = 0

    // MARK: Being asked

    func isWatching(_ e: Entity, _ k: Watch.Kind? = nil) -> Bool { watches.contains { $0.e === e && (k == nil || $0.kind == k) } }
    func watch(_ e: Entity, _ k: Watch.Kind) {
        if let i = watches.firstIndex(where: { $0.e === e && $0.kind == k }) { watches.remove(at: i) } else { watches.append(Watch(e, k, Store.shared.host.epoch)); if k != .awake { Alerts.shared.allow() } }
        if k == .awake { stayAwake(); Insights.shared.look(force: true) }; AppControl.shared.retune(); changes += 1; AppControl.shared.shell?.tick()
    }
    /// While there is something to stay awake for, macOS is asked not to go to sleep by itself. The request ends with this app at the latest.
    private var awake = IOPMAssertionID(0)
    private func stayAwake() {
        let names = watches.filter { $0.kind == .awake }.map(\.name); if awake != 0 { IOPMAssertionRelease(awake); awake = 0 }
        if !names.isEmpty { IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Until \(names.joined(separator: " and ")) \(names.count == 1 ? "ends" : "end")" as CFString, &awake) }
    }
    func tell(_ e: Entry) { news.insert(e, at: 0); if news.count > 6 { news.removeLast(news.count - 6) } }
    func clear(_ e: Entry) { news.removeAll { $0.id == e.id }; Insights.shared.look(force: true); AppControl.shared.shell?.tick() }

    private var alone = true
    private func check(_ s: Store) {
        for w in watches {
            let e = w.e, t = s.host.epoch, ran = e.started > 0 && e.started.isFinite ? t - e.started : t - w.began; var title = "", text = ""
            if w.gone, w.kind == .awake {
                watches.removeAll { $0 === w }; stayAwake(); add(Entry(t: t, kind: .watched, title: "\(w.name) has ended", text: "It ran for \(Fmt.duration(ran)). \(awake == 0 ? "The Mac may go to sleep again." : "")", bundle: e.bundle, glyph: e.glyph)); Insights.shared.hurry(); continue
            }
            if w.kind == .awake { continue }
            if w.gone { title = "\(w.name) has ended"; text = "It ran for \(Fmt.duration(ran)) and used \(Lookout.work(e.cpuTime)) of processor time." }
            else if w.kind == .quiet {
                if w.busy { if w.worked == 0 { w.worked = t }; w.calm = 0; continue }; if w.worked == 0 { continue }; if w.calm == 0 { w.calm = t }; if t - w.calm < 20 { continue }
                title = "\(w.name) has gone quiet"; text = "It worked for \(Fmt.duration(w.calm - w.worked)) after you asked."
            } else { continue }
            watches.removeAll { $0 === w }; let n = Entry(t: t, kind: .watched, title: title, text: text, bundle: e.bundle, glyph: e.glyph); news.insert(n, at: 0); add(n); Alerts.shared.send("watch \(e.id)", title, text, ["page": PageID.overview.rawValue, "about": ""])
        }
        if watches.isEmpty != alone { alone = watches.isEmpty; AppControl.shared.retune() }; if news.count > 6 { news.removeLast(news.count - 6) }; if let n = news.first, n.t == s.host.epoch { Insights.shared.hurry() }
    }
    static func work(_ ns: UInt64) -> String { let s = Double(ns) / 1e9; return s < 60 ? Fmt.fix(s, 0) + " s" : Fmt.duration(s) }

    // MARK: Keeping the log

    private struct Seen { var name: String, bundle: String, glyph: String, started: Double }
    private var apps: [String: Seen] = [:], primed = false, online = 0.0, offline = 0.0, plugged: Bool?, slept = 0.0, crashLook = -1e9, reports = Set<String>()
    private struct Spell { var entry: Entry, last: Double, kept = 0.0 }
    private var spells: [Entry.Kind: Spell] = [:]

    func start() {
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.slept = Date().timeIntervalSince1970 }
        c.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in guard let s = self, s.slept > 0 else { return }; let now = Date().timeIntervalSince1970; if now - s.slept > 60 { s.add(Entry(t: s.slept, until: now, kind: .sleep, title: "Asleep", glyph: "moon.zzz")) }; s.slept = 0 }
        Archive.shared.entries { [weak self] l in guard let s = self else { return }; s.log = (s.log + l).sorted { $0.t > $1.t }; s.changes += 1; s.reports.formUnion(l.map(\.file).filter { !$0.isEmpty }) }
    }
    func add(_ e: Entry) {
        if let i = log.firstIndex(where: { $0.id == e.id }) { log[i] = e } else { let i = log.firstIndex { $0.t <= e.t } ?? log.count; log.insert(e, at: i); if log.count > 2000 { log.removeLast(200) } }
        changes += 1; Archive.shared.note(e)
    }
    func forget() { log = []; news = []; changes += 1 }

    func look(light: Bool = false) {
        let s = Store.shared; if !light { check(s) }; let h = s.host, t = h.epoch; guard t > 0 else { return }
        if !light { apps(s, t); Silence.shared.look() }
        spells(s, h, t)
    }
    /// Apps, by their main process. The first look only learns what is there.
    private func apps(_ s: Store, _ t: Double) {
        var now: [String: Seen] = [:]; for g in s.groups where g.key.hasPrefix("app:") && !g.system { if let l = g.lead, l.who.kind == .app { now[g.key] = Seen(name: g.name, bundle: g.bundle, glyph: g.glyph, started: l.started) } }
        if primed {
            for (k, a) in now where apps[k] == nil && t - a.started < 120 { add(Entry(t: max(a.started, t - 120), kind: .opened, title: "\(a.name) opened", bundle: a.bundle, glyph: a.glyph)) }
            for (k, a) in apps where now[k] == nil { add(Entry(t: t, kind: .ended, title: "\(a.name) quit", text: "It was open for \(Fmt.duration(t - a.started)).", bundle: a.bundle, glyph: a.glyph)) }
        }
        apps = now; primed = true
    }
    private func spells(_ s: Store, _ h: HostSample, _ t: Double) {
        spell(.heat, h.thermal >= 2, t, least: 30, lull: 120, "thermometer.high") { ("Heat slowed the Mac down", s.top(.energy, 1).first.map { "\($0.name) was drawing the most power." } ?? "") }
        spell(.memory, h.memory.pressure >= 4, t, least: 15, lull: 90, "memorychip") { ("Memory ran out", s.top(.memory, 1).first.map { "\($0.name) held the most, \(Fmt.memory($0.memory))." } ?? "") }
        spell(.busy, h.cpu > 92, t, least: 180, lull: 60, "cpu") { ("Every core was busy", Lookout.list(s.top(.cpu, 3).map(\.name)) + " wanted the most.") }
        if let v = h.volumes.first(where: { $0.mount == "/" }), v.total > 0 { spell(.disk, Double(v.free) < Double(v.total) * 0.05, t, least: 5, lull: 3600, "internaldrive") { ("The startup disk was nearly full", "\(Fmt.storage(v.free)) was left.") } }
        let up = h.links.contains { $0.outside && $0.up }; if up { online = t }; if online > 0, !h.links.isEmpty { spell(.network, !up, t, least: 12, lull: 5, "wifi.slash") { ("The network was gone", "") } }
        if h.battery.present { let p = h.battery.plugged; if let old = plugged, old != p { add(Entry(t: t, kind: .power, title: p ? "Plugged in" : "Unplugged", text: "The battery was at \(h.battery.percent)%.", glyph: p ? "powerplug" : "battery.50")) }; plugged = p }
        if h.time - crashLook > 45, Archive.shared.isOpen { crashLook = h.time; crashes(since: t - 7 * 86400) }
    }
    /// Something that lasts. It goes into the log once it has lasted long enough, and grows there until it is over.
    private func spell(_ k: Entry.Kind, _ on: Bool, _ t: Double, least: Double, lull: Double, _ glyph: String, _ words: () -> (String, String)) {
        guard var p = spells[k] else { if on { spells[k] = Spell(entry: Entry(t: t, until: t, kind: k, title: "", glyph: glyph), last: t) }; return }
        if on { p.last = t; p.entry.until = t; if t - p.entry.t >= least, t - p.kept > 60 { p.kept = t; (p.entry.title, p.entry.text) = words(); add(p.entry) }; spells[k] = p; return }
        if t - p.last > lull { if p.kept > 0 { p.entry.until = p.last; add(p.entry) }; spells[k] = nil }
    }
    static func list(_ a: [String]) -> String { a.count < 2 ? a.first ?? "" : a.dropLast().joined(separator: ", ") + " and " + a.last! }

    /// A job run by hand or by a script that did real work before it ended. Called by the store as each process goes.
    func ended(_ p: Proc, _ at: Double) {
        guard primed, p.who.kind == .script || p.who.kind == .tool, at - p.started > 120, p.cpuTime > 45_000_000_000, p.isMine else { return }
        add(Entry(t: at, kind: .finished, title: "\(p.name) ended", text: "It ran for \(Fmt.duration(at - p.started))\(p.detail.hasPrefix("in ") ? " " + p.detail : "") and used \(Lookout.work(p.cpuTime)) of processor time.", bundle: p.bundle, glyph: p.glyph))
    }

    // MARK: Crashes, from the reports macOS writes

    private static let desk = DispatchQueue(label: "engine.reports", qos: .utility)
    static var reportFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
    private func crashes(since: Double) {
        let known = reports, folder = Lookout.reportFolder
        Lookout.desk.async {
            guard let l = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }; var found: [Entry] = []
            for u in l where u.pathExtension == "ips" && !known.contains(u.path) && !u.lastPathComponent.hasPrefix("ExcUserFault") {
                guard let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970, d > since, let e = Lookout.crash(u, d) else { continue }; found.append(e)
            }
            if !found.isEmpty { DispatchQueue.main.async { for e in found where self.reports.insert(e.file).inserted { self.add(e) } } }
        }
    }
    /// The first line of a report says what it is about, the rest how it came to an end.
    static func crash(_ u: URL, _ t: Double) -> Entry? {
        guard let d = try? Data(contentsOf: u), let cut = d.firstIndex(of: 10), let head = try? JSONSerialization.jsonObject(with: d[..<cut]) as? [String: Any], head["bug_type"] as? String == "309" else { return nil }
        let body = (try? JSONSerialization.jsonObject(with: d[d.index(after: cut)...])) as? [String: Any], name = (head["app_name"] as? String) ?? (body?["procName"] as? String) ?? "A program", path = body?["procPath"] as? String ?? ""
        let bundle = path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } ?? "", x = body?["exception"] as? [String: Any], signal = x?["signal"] as? String ?? "", why = (body?["termination"] as? [String: Any])?["namespace"] as? String ?? ""
        let text = switch signal { case "SIGSEGV", "SIGBUS": "It reached for memory that was not its own."; case "SIGABRT": "It gave up after an error of its own."; case "SIGTRAP", "SIGILL": "One of its own checks failed."; case "SIGKILL": why == "CODESIGNING" ? "macOS stopped it because its signature did not match." : "macOS stopped it."; case "SIGFPE": "It tried a sum with no answer."; default: "" }
        return Entry(t: t, kind: .crashed, title: "\(name) crashed", text: text, bundle: bundle, glyph: "exclamationmark.octagon", file: u.path)
    }

    // MARK: Coming back

    private var hidden = Date().timeIntervalSince1970
    /// A sentence about what happened while nobody was looking.
    private(set) var away: (title: String, text: String, at: Double)?
    func seen(_ on: Bool) {
        let now = Date().timeIntervalSince1970; if !on { hidden = now; return }; if now - hidden > 600 { recall(from: hidden, to: now) }
    }
    func recall(from a: Double, to b: Double) {
        let l = log.filter { $0.t > a || $0.until > a }; guard !l.isEmpty else { return }; var said: [String] = []
        func names(_ k: Entry.Kind, _ drop: String) -> [String] { var n: [String] = []; for e in l where e.kind == k { let s = e.title.hasSuffix(drop) ? String(e.title.dropLast(drop.count)) : e.title; if !n.contains(s) { n.append(s) } }; return n }
        func some(_ n: [String]) -> String { n.count > 3 ? "\(n[0]), \(n[1]) and \(n.count - 2) more" : Lookout.list(n) }
        let c = names(.crashed, " crashed"); if !c.isEmpty { said.append("\(some(c)) crashed") }
        let j = names(.finished, " ended"); if !j.isEmpty { said.append("\(some(j)) ended") }
        let m = names(.silent, " stopped responding"); if !m.isEmpty { said.append("\(some(m)) stopped responding") }
        for (k, w) in [(Entry.Kind.heat, "heat slowed the Mac for"), (.memory, "memory was full for"), (.network, "the network was gone for"), (.busy, "every core was busy for")] { let s = l.filter { $0.kind == k }.reduce(0) { $0 + min($1.until, b) - max($1.t, a) }; if s > 20 { said.append("\(w) \(Fmt.duration(s))") } }
        let q = names(.ended, " quit"); if !q.isEmpty && said.count < 3 { said.append("\(some(q)) quit") }
        guard !said.isEmpty else { return }; let t = Lookout.list(Array(said.prefix(4))); away = ("While you were away for \(Fmt.duration(b - a))", (["heat ", "memory ", "the ", "every "].contains { t.hasPrefix($0) } ? t.prefix(1).uppercased() + t.dropFirst() : t) + ".", b); Insights.shared.look(force: true)
    }
    func welcome() { away = nil; Insights.shared.look(force: true); AppControl.shared.shell?.tick() }
}
