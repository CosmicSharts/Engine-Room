//  Silence.swift
//  Apps that have stopped answering macOS: they still run, but no click or key gets through to them.

import AppKit
import EngineC

final class Silence {
    static let shared = Silence()
    /// Since when each of them has not answered, by process.
    private(set) var since: [Int32: Double] = [:]
    private var asked = -1e9, asking = false, kept: [Int32: Entry] = [:]
    private let desk = DispatchQueue(label: "engine.silence", qos: .utility)
    /// Who does the asking. A test puts something else in its place.
    var ask: ([Int32]) -> [Int32] = { pids in
        var out = [Bool](repeating: false, count: pids.count); guard !pids.isEmpty, er_silent(pids, &out, Int32(pids.count)) > 0 else { return [] }; return zip(pids, out).filter(\.1).map(\.0)
    }

    /// macOS says when something changes. Asking now and then as well costs next to nothing and catches what was so before.
    func start() { _ = er_on_silent { DispatchQueue.main.async { Silence.shared.hurry() } } }
    func hurry() { asked = -1e9; look() }
    func look() {
        let s = Store.shared, wait: Double = !since.isEmpty ? 2 : AppControl.shared.windowVisible ? 5 : 30; guard !asking, abs(s.host.time - asked) >= wait else { return }
        let pids = s.list.filter { $0.who.kind == .app && $0.pid != getpid() && !$0.isStopped }.map(\.pid); asked = s.host.time; asking = true
        desk.async { [ask] in let l = ask(pids); DispatchQueue.main.async { self.asking = false; self.take(l) } }
    }
    /// A paused app cannot answer either, but that is no fault of its own.
    func take(_ l: [Int32], since from: Double? = nil) {
        let s = Store.shared, t = s.host.epoch, now = Set(l), was = since; for p in l where since[p] == nil { since[p] = from ?? t }
        for pid in was.keys where !now.contains(pid) { since[pid] = nil; if var e = kept[pid] { e.until = t; e.text = s.procs[pid] == nil ? "It ended without answering again." : "It answered again by itself."; Lookout.shared.add(e); kept[pid] = nil } }
        // It goes into the log once it has lasted long enough to be a nuisance, and grows there.
        for (pid, from) in since where t - from >= 10 { guard let p = s.procs[pid] else { continue }; if let e = kept[pid], t - e.until < 60 { continue }
            var e = kept[pid] ?? Entry(t: from, kind: .silent, title: "\(p.name) stopped responding", bundle: p.bundle, glyph: "hourglass"); e.until = t; kept[pid] = e; Lookout.shared.add(e) }
        if since.count != was.count || Set(since.keys) != Set(was.keys) { Insights.shared.look(force: true); AppControl.shared.shell?.tick() }
    }
    func forget() { since = [:]; kept = [:]; asked = -1e9; asking = false }
}

extension Entity {
    /// How long it has not answered macOS, in seconds. For an app with helpers its main process counts.
    var silentFor: Double? {
        if Silence.shared.since.isEmpty { return nil }; let l = (self as? Proc).map { [$0] } ?? (self as? AppGroup)?.procs ?? []
        return l.compactMap { Silence.shared.since[$0.pid] }.min().map { max(0, Store.shared.host.epoch - $0) }
    }
}
