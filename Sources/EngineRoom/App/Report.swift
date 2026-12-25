//  Report.swift
//  The process list as a spreadsheet file, and a summary to paste into a message.

import AppKit
import UniformTypeIdentifiers

enum Report {
    static func csv() -> String {
        func q(_ s: String) -> String { s.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        func n(_ v: Float, _ d: Int = 2) -> String { v.isFinite ? String(format: "%.\(d)f", v) : "" }
        var l = ["Process ID,Name,Detail,App,User,CPU %,Memory bytes,GPU %,Watts,Disk read bytes/s,Disk written bytes/s,Received bytes/s,Sent bytes/s,CPU seconds,Threads,Peak memory bytes,Total read bytes,Total written bytes,Started,Parent ID,Path"]; let iso = ISO8601DateFormatter()
        for p in Store.shared.list.sorted(by: { $0.steady.cpu > $1.steady.cpu }) { let f = p.steady
            l.append([String(p.pid), q(p.name), q(p.detail), q(p.group?.name ?? ""), q(p.who.user), n(f.cpu), String(p.memory), n(f.gpu), n(f.watts, 3), n(f.diskRead, 0), n(f.diskWrite, 0), n(f.netIn, 0), n(f.netOut, 0), n(Float(p.cpuTime) / 1e9), String(max(p.threads, 0)), String(p.peak), String(p.readTotal), String(p.writtenTotal), iso.string(from: Date(timeIntervalSince1970: p.started)), String(p.raw.ppid), q(p.who.path)].joined(separator: ",")) }
        return l.joined(separator: "\n") + "\n"
    }
    static func export(_ w: NSWindow?) {
        guard let w else { return }; let text = csv(), p = NSSavePanel(), f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm"; p.nameFieldStringValue = "Processes \(f.string(from: Date())).csv"; p.allowedContentTypes = [.commaSeparatedText]
        p.beginSheetModal(for: w) { r in guard r == .OK, let u = p.url else { return }; do { try text.write(to: u, atomically: true, encoding: .utf8) } catch { NSAlert(error: error).beginSheetModal(for: w) } }
    }
    static func text() -> String {
        let s = Store.shared, h = s.host, m = h.memory
        let day = DateFormatter(); day.dateStyle = .long; day.timeStyle = .short                                                      // not "today": it may be read tomorrow
        var l = ["\(s.chip), \(day.string(from: Date(timeIntervalSince1970: h.epoch)))", "CPU \(Fmt.whole(h.cpu)), GPU \(Fmt.whole(h.gpu.utilization)), memory \(Fmt.memory(m.total - m.free - m.cached)) of \(Fmt.memory(m.total)), swap \(Fmt.memory(m.swap_used))",
                 "Disk \(Fmt.rate(h.diskRead)) read, \(Fmt.rate(h.diskWrite)) written. Network \(Fmt.rate(h.netIn)) in, \(Fmt.rate(h.netOut)) out." + (h.totalWatts.isFinite ? " Power \(Fmt.watts(h.totalWatts))." : ""), ""]
        for r in Resource.allCases { let t = s.top(r, 5); if !t.isEmpty { l.append("\(r.title): " + t.map { "\($0.name) \(Entity.format(r, $0.value(r)))" }.joined(separator: ", ")) } }
        if !Insights.shared.list.isEmpty { l.append(""); l += Insights.shared.list.map { "• \($0.title). \($0.text)" } }
        return l.joined(separator: "\n")
    }
}
