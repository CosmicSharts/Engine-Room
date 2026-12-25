//  Insights.swift
//  Turns the figures into a few plain sentences worth acting on.

import AppKit
import EngineC
import IOKit.pwr_mgt

struct Insight {
    enum Level: Int { case note, notice, warning, done }
    let id: String, level: Level, title: String, text: String
    var entity: Entity?
    var page: PageID?
    var actionTitle = "", action: (() -> Void)?
}

final class Insights {
    static let shared = Insights()
    private(set) var list: [Insight] = []
    struct Awake { let pid: Int32, name: String, reason: String; var since: Double, display: Bool }
    private(set) var awake: [Awake] = []
    private var lastLook = 0.0, lastSlow = 0.0
    // Once-a-minute memory readings per app, for spotting steady growth.
    private var memory: [Int32: [Float]] = [:], lastMinute = 0.0
    private var busySince: [Int32: Double] = [:], fullSince = 0.0, gpuFullSince = 0.0

    /// Something new to say: do not wait for the next round.
    func hurry() { lastLook = 0 }
    func look(force: Bool = false) {
        let s = Store.shared, t = s.host.time
        if t - lastMinute >= 60 {
            lastMinute = t
            for g in s.groups { var a = memory[g.id] ?? []; a.append(Float(g.memory)); if a.count > 15 { a.removeFirst() }; memory[g.id] = a }
            let live = Set(s.groups.map(\.id)); memory = memory.filter { live.contains($0.key) }; busySince = busySince.filter { live.contains($0.key) }
        }
        for g in s.groups where !g.system { if g.steady.cpu > 90 { if busySince[g.id] == nil { busySince[g.id] = t } } else if g.steady.cpu < 60 { busySince[g.id] = nil } }
        if s.host.cpu > 92 { if fullSince == 0 { fullSince = t } } else if s.host.cpu < 85 { fullSince = 0 }
        if s.host.gpu.utilization > 92 { if gpuFullSince == 0 { gpuFullSince = t } } else if s.host.gpu.utilization < 80 { gpuFullSince = 0 }
        guard force || lastLook == 0 || t - lastLook >= 2.5 else { return }
        lastLook = t; if t - lastSlow > 10 || force { lastSlow = t; awake = Insights.assertions() }
        list = work().sorted { $0.level.rawValue > $1.level.rawValue }
    }

    private func work() -> [Insight] {
        let s = Store.shared, h = s.host, m = h.memory; var out: [Insight] = []
        // What the user asked about, and what happened out of sight
        for n in Lookout.shared.news where n.bill != 0 { out.append(Insight(id: "news\(n.id)", level: .done, title: n.title, text: n.text, actionTitle: "See what it used") { Lookout.shared.clear(n); if let s = AppControl.shared.shell { s.open(.measure); (s.current as? MeasurePage)?.choose(n.bill) } }) }
        for n in Lookout.shared.news where n.bill == 0 { out.append(Insight(id: "news\(n.id)", level: .done, title: n.title, text: n.text, actionTitle: "Clear") { Lookout.shared.clear(n) }) }
        if let a = Lookout.shared.away { if h.epoch - a.at < 600 { out.append(Insight(id: "away", level: .done, title: a.title, text: a.text, actionTitle: "Open the log") { Lookout.shared.welcome(); AppControl.shared.shell?.open(.history) }) } }
        func names(_ a: [String]) -> String { a.count == 1 ? a[0] : a.count == 2 ? "\(a[0]) and \(a[1])" : a.prefix(2).joined(separator: ", ") + " and \(a.count - 2) more" }

        // Apps nothing gets through to
        for g in s.groups { guard let t = g.silentFor, t >= 3 else { continue }
            out.append(Insight(id: "silent \(g.id)", level: .warning, title: "\(g.name) is not responding", text: "Clicks and keys have not got through to it for \(Fmt.duration(max(t, 1))). It may only be busy and come back by itself. Forcing it to quit loses whatever it has not saved.", entity: g, actionTitle: "Force it to quit…") { Act.quit([g], from: AppControl.shared.shell?.window) }) }

        // Memory
        if m.pressure >= 2, let g = s.top(.memory, 1).first {
            out.append(Insight(id: "pressure", level: m.pressure >= 4 ? .warning : .notice, title: m.pressure >= 4 ? "Memory has run out" : "Memory is getting tight",
                               text: "\(g.name) holds \(Fmt.memory(g.memory)), more than anything else. Quitting it would free the most.", entity: g, page: .memory))
        } else if m.total > 0, let g = s.top(.memory, 1).first, g.memory > m.total {
            out.append(Insight(id: "over", level: .notice, title: "\(g.name) holds more memory than this Mac has",
                               text: "\(g.procs.count > 1 ? "Its \(g.procs.count) processes hold" : "It holds") \(Fmt.memory(g.memory)) and there is \(Fmt.memory(m.total)) in all, so macOS keeps the rest squeezed or on the SSD.", entity: g, page: .memory))
        }
        let back = s.back(at: h.time - 600)
        if s.time.count > 60 {
            let was = s.at(.swap, back), grew = Float(m.swap_used) - was
            if grew > 512e6 { out.append(Insight(id: "swap", level: .notice, title: "Swap grew by \(Fmt.memory(UInt64(grew)))", text: "In the last \(Fmt.duration(h.time - s.time[back])) macOS moved memory out to the SSD to make room. Things slow down when it has to come back.", page: .memory)) }
        }
        var growers: [(AppGroup, Float, Int)] = []
        for g in s.groups { guard let a = memory[g.id], a.count >= 8, let first = a.first, let last = a.last else { continue }
            let ups = zip(a, a.dropFirst()).filter { $1 > $0 * 1.005 }.count
            if last - first > max(400e6, first * 0.3), ups >= a.count * 7 / 10 { growers.append((g, last - first, a.count)) } }
        if let (g, d, n) = growers.max(by: { $0.1 < $1.1 }) { out.append(Insight(id: "grow\(g.id)", level: .notice, title: "\(g.name) keeps growing", text: "It took \(Fmt.memory(UInt64(d))) more memory in \(n) minutes without giving any back. If that is not expected, it may be leaking.", entity: g)) }

        // Heat and power
        if h.thermal > 0 { out.append(Insight(id: "heat", level: h.thermal > 1 ? .warning : .notice, title: "The Mac is slowing itself down to stay cool", text: s.top(.energy, 1).first.map { "\($0.name) is drawing the most power, \(Fmt.watts($0.steady.watts))." } ?? "", entity: s.top(.energy, 1).first, page: .energy)) }
        if h.battery.present, h.battery.plugged, !h.battery.charging, h.battery.watts < -3 { out.append(Insight(id: "adapter", level: .notice, title: "The battery is draining while plugged in", text: "The Mac needs more than its \(h.battery.adapter_watts) W adapter supplies, so the battery makes up \(Fmt.watts(-h.battery.watts)).", page: .energy)) }

        // Processor and graphics
        if fullSince > 0, h.time - fullSince > 45 {
            out.append(Insight(id: "full", level: .notice, title: "Every core is busy", text: "Work has been queueing for \(Fmt.duration(h.time - fullSince)). \(names(s.top(.cpu, 3).map(\.name))) want the most.", entity: s.top(.cpu, 1).first, page: .cpu))
        }
        let shares = s.top(.gpu, 6).filter { $0.steady.gpu > 8 }
        if gpuFullSince > 0, h.time - gpuFullSince > 45, shares.count > 1 { out.append(Insight(id: "gpu", level: .note, title: "\(names(shares.map(\.name))) are sharing the GPU", text: "It has been full for \(Fmt.duration(h.time - gpuFullSince)), so each one runs slower than it would alone.", entity: shares[0], page: .gpu)) }
        let front = NSWorkspace.shared.frontmostApplication?.localizedName
        if fullSince == 0, let g = s.groups.filter({ (busySince[$0.id].map { h.time - $0 > 300 } ?? false) && $0.name != front }).max(by: { $0.steady.cpu < $1.steady.cpu }) {
            out.append(Insight(id: "busy\(g.id)", level: .note, title: "\(g.name) has been busy for \(Fmt.duration(h.time - busySince[g.id]!))", text: "It is using \(Fmt.fix(Double(g.steady.cpu) / 100, 1)) cores in the background.", entity: g))
        }
        let intel = s.list.filter { $0.isRosetta && $0.steady.cpu > 1 }
        if !intel.isEmpty { out.append(Insight(id: "intel", level: .note, title: "\(names(Array(Set(intel.map(\.group.name))).sorted())) \(Set(intel.map(\.group.id)).count == 1 ? "is" : "are") made for Intel", text: "macOS translates it as it runs, which costs speed and battery. Look for an Apple silicon version.", entity: intel.max { $0.steady.cpu < $1.steady.cpu })) }

        // Storage
        if let v = h.volumes.first(where: { $0.mount == "/" }), v.total > 0, Double(v.free) < Double(v.total) * 0.08 { out.append(Insight(id: "disk", level: Double(v.free) < Double(v.total) * 0.03 ? .warning : .notice, title: "The startup disk is nearly full", text: "\(Fmt.storage(v.free)) is left of \(Fmt.storage(v.total)). macOS needs room for swap and updates.", page: .disk)) }

        // Doors left open
        let open = Port.open(s.connections).filter { $0.reach == .network && !$0.system }
        if !open.isEmpty { out.append(Insight(id: "ports", level: .note, title: open.count == 1 ? "\(open[0].name) accepts connections from outside" : "\(open.count) ports accept connections from outside", text: names(Array(NSOrderedSet(array: open.map(\.name))) as! [String]) + " can be reached by other computers on your network, not just this Mac.", page: .ports)) }

        // Housekeeping
        let stuck = s.list.filter { $0.isStopped && $0.memory > 0 }
        if let p = stuck.first {
            let apps = Array(NSOrderedSet(array: stuck.map(\.group.name))) as! [String]
            let text = stuck.count == 1 ? "Process \(p.pid)\(p.detail.isEmpty ? "" : ", \(p.detail),") keeps its memory but does no work until it is resumed." : "They keep their memory but do no work until they are resumed. They belong to \(names(apps))."
            out.append(Insight(id: "paused", level: .note, title: stuck.count == 1 ? "\(p.name) is paused" : "\(stuck.count) processes are paused", text: text, entity: p, actionTitle: "Resume") { Act.pause(stuck, false) })
        }
        let zombies = s.list.filter { $0.isZombie }
        if zombies.count > 8 { let parents = Dictionary(grouping: zombies, by: { $0.raw.ppid }).max { $0.value.count < $1.value.count }; let who = parents.flatMap { s.procs[$0.key] }
            out.append(Insight(id: "zombies", level: .note, title: "\(zombies.count) ended processes were never cleared", text: who.map { "\($0.name) started most of them and has not collected their results. They use no memory; quitting \($0.name) clears them." } ?? "They use no memory.", entity: who)) }
        for m in Meters.shared.running { out.append(Insight(id: "meter \(m.bill.id)", level: .note, title: m.waiting ? "Waiting for \(m.bill.name) to start" : "Measuring \(m.bill.kind == .mac ? "the whole Mac" : m.bill.name)", text: m.waiting ? "Everything it uses will be counted from its first moment." : m.bill.seconds < 2 ? "It has just begun." : "\(Fmt.duration(m.bill.seconds)) so far: \(m.bill.words).", entity: nil, page: nil, actionTitle: "Stop") { Meters.shared.stop(m) }) }
        for w in Lookout.shared.watches where w.kind == .awake { out.append(Insight(id: "awake-for \(w.e.id)", level: .note, title: "Staying awake until \(w.name) ends", text: "The Mac will not go to sleep by itself before then. The screen still can.", entity: w.e, page: nil, actionTitle: "Let it sleep", action: { Lookout.shared.watch(w.e, .awake) })) }
        let holders = awake.filter { $0.pid != getpid() && $0.name != "powerd" && h.epoch - $0.since > 1800 }
        if let a = holders.first, !h.battery.plugged { out.append(Insight(id: "awake", level: .notice, title: "\(a.name) is keeping the Mac awake on battery", text: a.reason.isEmpty ? "It has done so for \(Fmt.duration(h.epoch - a.since))." : a.reason.hasPrefix("For ") ? "It is doing so for \(a.reason.dropFirst(4))." : "Its reason: \(a.reason).", page: .energy)) }
        return out
    }

    /// Who has asked macOS not to sleep, and why.
    static func assertions() -> [Awake] {
        var d: Unmanaged<CFDictionary>?; guard IOPMCopyAssertionsByProcess(&d) == kIOReturnSuccess, let all = d?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        var out: [Awake] = [], at: [String: Int] = [:]
        for (pid, list) in all { for a in list {
            guard let type = a["AssertType"] as? String, ["PreventUserIdleSystemSleep", "PreventSystemSleep", "NoIdleSleepAssertion", "PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"].contains(type), (a["AssertLevel"] as? Int ?? 255) != 0 else { continue }
            let p = Store.shared.procs[pid.int32Value], name = p?.group.map { $0.system ? p!.name : $0.name } ?? (a["Process Name"] as? String ?? "Process \(pid)")
            let why = reason(a, name), key = name + "|" + why, since = (a["AssertStartWhen"] as? Date)?.timeIntervalSince1970 ?? 0, display = type.contains("Display")
            if let i = at[key] { out[i].since = min(out[i].since, since); out[i].display = out[i].display || display } else { at[key] = out.count; out.append(Awake(pid: pid.int32Value, name: name, reason: why, since: since, display: display)) } } }
        func order(_ a: Awake) -> (Int, Double, Int32) { (a.name == "powerd" ? 1 : 0, a.since, a.pid) }        // macOS's own reason last
        return out.sorted { order($0) < order($1) }
    }
    /// Apps word these for programmers. Keep what a person could use, and say nothing when there is nothing.
    private static func reason(_ a: [String: Any], _ name: String) -> String {
        if let d = a["Details"] as? String, let r = d.range(of: "on behalf of '") {          // caffeinate says whom it is working for
            let rest = d[r.upperBound...]
            if let q = rest.range(of: "(pid "), let pid = Int32(rest[q.upperBound...].prefix { $0.isNumber }), let p = Store.shared.procs[pid] { return "For " + p.name + (p.detail.hasPrefix("in ") ? " " + p.detail : "") }
            if let e = rest.firstIndex(of: "'") { return "For " + (String(rest[..<e]) as NSString).lastPathComponent }
        }
        guard var w = [a["HumanReadableReason"], a["AssertName"]].compactMap({ $0 as? String }).first(where: { $0 != $0.uppercased() && !$0.hasPrefix("com.") && $0.count < 90 }) else { return "" }
        if w.range(of: "prevent sleep while display is on", options: .caseInsensitive) != nil { return "The display is on" }
        var least = 2; if w.lowercased().hasPrefix(name.lowercased()) { w = String(w.dropFirst(name.count)).trimmingCharacters(in: CharacterSet(charactersIn: " -:()")); least = 3 }
        return w.split(separator: " ").filter { $0.contains(where: \.isLetter) }.count < least ? "" : w.prefix(1).uppercased() + w.dropFirst()
    }
}

/// A port something is waiting on for connections.
struct Port {
    enum Reach { case thisMac, network }
    let id: Int64, port: Int, pid: Int32, name: String, detail: String, folder: String, reach: Reach, tcp: Bool, addresses: [String], system: Bool, proc: Proc?
    static func open(_ all: [Connection]) -> [Port] {
        var seen: [String: Port] = [:], order: [String] = []; let s = Store.shared
        for c in all where c.listening && c.lport > 0 {
            let p = s.procs[c.pid], k = "\(c.lport)/\(c.pid)/\(c.tcp)", local = c.laddr.hasPrefix("127.") || c.laddr == "::1" || c.laddr.hasPrefix("fe80::1")
            let addr = c.laddr.isEmpty || c.laddr == "0.0.0.0" || c.laddr == "::" || c.laddr == "*" ? "every address" : c.laddr
            if let q = seen[k] { seen[k] = Port(id: q.id, port: q.port, pid: q.pid, name: q.name, detail: q.detail, folder: q.folder, reach: local ? q.reach : .network, tcp: q.tcp, addresses: q.addresses.contains(addr) ? q.addresses : q.addresses + [addr], system: q.system, proc: q.proc); continue }
            order.append(k)
            seen[k] = Port(id: Int64(c.lport) << 32 | Int64(c.pid), port: c.lport, pid: c.pid, name: p?.name ?? c.process, detail: p?.detail ?? "", folder: p?.who.place ?? "", reach: local ? .thisMac : .network, tcp: c.tcp, addresses: [addr], system: p.map { $0.who.kind == .system || $0.who.kind == .kernel } ?? true, proc: p)
        }
        return order.compactMap { seen[$0] }
    }
}
