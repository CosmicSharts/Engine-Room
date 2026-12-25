//  Jobs.swift
//  What starts by itself. Apps and people hand jobs to macOS's own starter (launchd), each with a timetable, and there is a list of
//  apps to open at login. An ordinary user may read both. Nothing here runs unless somebody looks at the page about it.

import AppKit
import EngineC

/// When a job runs.
struct Timetable {
    var always = false, again = "", first = false, every = 0.0, times: [DateComponents] = [], watched: [String] = [], disk = false, asked = false, events = false
    init() {}
    init(_ d: [String: Any]) {
        first = d["RunAtLoad"] as? Bool ?? false; always = (d["KeepAlive"] as? Bool ?? false) || (d["OnDemand"] as? Bool) == false
        if let k = d["KeepAlive"] as? [String: Any] {
            if (k["SuccessfulExit"] as? Bool) == false { again = "again whenever it fails" } else if (k["Crashed"] as? Bool) == true { again = "again whenever it crashes" }
            else if (k["SuccessfulExit"] as? Bool) == true { again = "again whenever it finishes" } else if let p = (k["PathState"] as? [String: Any])?.keys.first { again = "while “\((p as NSString).lastPathComponent)” is there" }
            else if (k["NetworkState"] as? Bool) == true { again = "while there is a network" } else { again = "again when needed" }
        }
        every = (d["StartInterval"] as? NSNumber)?.doubleValue ?? 0
        let c = d["StartCalendarInterval"] as? [[String: Any]] ?? (d["StartCalendarInterval"] as? [String: Any]).map { [$0] } ?? []
        times = c.map { e in
            func n(_ k: String) -> Int? { (e[k] as? NSNumber)?.intValue }
            return DateComponents(month: n("Month"), day: n("Day"), hour: n("Hour"), minute: n("Minute"), weekday: n("Weekday").map { $0 % 7 + 1 })          // launchd's Sunday is 0 or 7, the calendar's 1
        }
        watched = (d["WatchPaths"] as? [String] ?? []) + (d["QueueDirectories"] as? [String] ?? []); disk = d["StartOnMount"] as? Bool ?? false
        asked = d["MachServices"] != nil || d["Sockets"] != nil; events = d["LaunchEvents"] != nil
    }

    // MARK: In words

    /// "At login, then every 15 minutes". `start` is what counts as the beginning: a login, or the Mac starting.
    func words(_ start: String = "At login") -> String {
        if always { return "All the time" }; var l: [String] = []
        if every > 0 { l.append(Timetable.span(every)) }; if !times.isEmpty { l.append(calendar) }; if let w = watched.first { l.append("When “\((w as NSString).lastPathComponent)” changes") }; if disk { l.append("When a disk is connected") }
        if l.isEmpty && !first { l.append(asked ? "When an app asks for it" : events ? "When something happens" : again.isEmpty ? "Only when asked" : "") }
        let rest = l.filter { !$0.isEmpty }.joined(separator: ", "); func small(_ s: String) -> String { s.hasPrefix("On ") || s.first?.isNumber == true ? s : s.prefix(1).lowercased() + s.dropFirst() }
        let base = !first ? rest : rest.isEmpty ? start : start + ", then " + small(rest); return again.isEmpty ? base : base.isEmpty ? again.prefix(1).uppercased() + again.dropFirst() : base + ", " + again
    }
    static func span(_ s: Double) -> String {
        let n = Int(s); if n > 7200 && n % 3600 != 0 || n > 120 && n % 60 != 0 { return "Every \(Fmt.duration(s))" }; for (u, w) in [(86400, "day"), (3600, "hour"), (60, "minute"), (1, "second")] where n >= u && n % u == 0 { return n == u ? "Every \(w)" : "Every \(n / u) \(w)s" }; return "Every \(Fmt.duration(s))"
    }
    private static let english: Calendar = { var c = Calendar(identifier: .gregorian); c.locale = Locale(identifier: "en_GB"); return c }()
    private static func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
    private static func list(_ s: [String]) -> String { s.count < 2 ? s.first ?? "" : s.dropLast().joined(separator: ", ") + " and " + s.last! }
    private var calendar: String {
        let days = Set(times.map { $0.weekday ?? 0 }), clocks = Set(times.map { c in c.hour.map { Timetable.two($0) + ":" + Timetable.two(c.minute ?? 0) } ?? "" }).sorted()
        if times.contains(where: { $0.day != nil || $0.month != nil }) {
            guard times.count == 1, let c = times.first else { return "At \(times.count) set times" }; let at = clocks[0].isEmpty ? "" : " at " + clocks[0]
            let months = Timetable.english.standaloneMonthSymbols; if let m = c.month { return "On \(c.day.map { "\($0) " } ?? "days in ")\(months[clamp(m, 1, 12) - 1])\(at)" }; return "On day \(c.day ?? 1) of the month\(at)"
        }
        if clocks == [""] {
            let m = Set(times.compactMap(\.minute)).sorted(); if days != [0] { return "Through \(Timetable.names(days))" }
            return m.isEmpty ? "Every minute" : m.count > 1 ? "\(m.count) times an hour" : m[0] == 0 ? "Every hour, on the hour" : "Every hour at :\(Timetable.two(m[0]))"
        }
        if times.count == 1, let h = times[0].hour, times[0].minute == nil { return (days == [0] ? "Every" : Timetable.names(days) + ", every") + " minute from \(Timetable.two(h)):00 to \(Timetable.two(h)):59" }
        if clocks.contains("") || times.count != days.count * clocks.count { return "At \(times.count) set times" }
        let on = days == [0] ? "Every day" : Timetable.names(days); return clocks.count > 3 ? "\(on), \(clocks.count) times" : "\(on) at \(Timetable.list(clocks))"
    }
    private static func names(_ d: Set<Int>) -> String {
        if d == [2, 3, 4, 5, 6] { return "Weekdays" }; if d == [1, 7] { return "Weekends" }; let n = english, l = d.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }
        return l.count == 1 ? n.standaloneWeekdaySymbols[clamp(l[0], 1, 7) - 1] + "s" : list(l.map { n.shortStandaloneWeekdaySymbols[clamp($0, 1, 7) - 1] })
    }
    /// The next time on the calendar, for jobs that have one.
    func next(_ now: Date = Date()) -> Date? { times.compactMap { Calendar.current.nextDate(after: now, matching: $0, matchingPolicy: .nextTime) }.min() }
    /// Roughly how often, for sorting: all the time first, then by the pause between runs.
    var order: Double { always ? 0 : every > 0 ? every : !times.isEmpty ? 86400 * 7 / Double(times.count * (times[0].weekday == nil ? 7 : 1)) : first ? 1e7 : 1e8 }
}

struct Job {
    /// Who set it up: the list of login items, this user, someone for every user, someone for the whole Mac, an app from inside itself, or a program only for as long as this login lasts.
    enum Home: Int { case login, mine, everyone, system, app, passing
        var words: String { ["Login items", "Your account", "Every account", "The whole Mac", "The app itself", "Until you log out"][rawValue] } }
    enum Now: Int { case running, failed, gone, waiting, off, absent }
    var label = "", home = Home.mine, file = "", program = "", args: [String] = [], folder = "", logs: [String] = [], when = Timetable()
    var name = "", detail = "", bundle = "", glyph = "gearshape"
    var loaded = false, off = false, gone = false, pid: Int32 = 0, runs = 0, code: Int32 = 0, signal: Int32 = 0, group: UInt64 = 0
    /// Everything it has used, all its runs and everything they started together, and what it is using now.
    var used = er_job_usage(), cpu: Float = 0
    var id: Int64 { "\(home.rawValue) \(label) \(file)".utf8.reduce(Int64(5381)) { $0 &* 33 &+ Int64($1) } }
    var now: Now { pid > 0 ? .running : gone ? .gone : off ? .off : home == .login ? .waiting : !loaded ? .absent : code != 0 || [4, 5, 6, 8, 10, 11].contains(signal) ? .failed : .waiting }
    var state: String {
        switch now { case .running: "Running"; case .waiting: home == .login ? "Not open" : "Waiting"; case .failed: code != 0 ? "Error \(code) last time" : "Crashed last time"; case .gone: "Its program is gone"; case .off: "Turned off"; case .absent: "Not loaded" }
    }
    var starts: String { home == .login ? "When you log in" : home == .passing ? when.words("Handed over by a program") : when.words(home == .system ? "When the Mac starts" : "At login") }
    var command: String { Namer.masked(args.isEmpty ? [program] : args).map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ").replacingOccurrences(of: NSHomeDirectory(), with: "~") }
    var proc: Proc? { pid > 0 ? Store.shared.procs[pid] : nil }
    /// A process that macOS starts again as soon as it ends.
    var comesBack: Bool { loaded && !off && when.always }

    // MARK: Names

    private static let heads: Set<String> = ["com", "org", "net", "io", "us", "de", "app", "dev", "co", "me", "ai", "uk", "eu", "ch", "fr", "jp", "tv", "ca", "se", "nl", "at", "it", "es", "so", "sh", "im", "info", "tech", "xyz", "edu", "local", "homebrew"]
    /// "com.google.GoogleUpdater.wake" without the parts that only keep programs apart.
    static func short(_ label: String) -> String {
        var p = label.split(separator: ".").map(String.init)
        if p.count > 1, p[0].count == 10, p[0].allSatisfy({ $0.isUppercase || $0.isNumber }) { p.removeFirst() }                     // a developer's number
        if p.count > 2, heads.contains(p[0].lowercased()) { p.removeFirst(2) } else if p.count == 2, heads.contains(p[0].lowercased()) { p.removeFirst() }
        while p.count > 1, let l = p.last, l.count >= 12, l.allSatisfy(\.isHexDigit) { p.removeLast() }
        return p.joined(separator: " ")
    }
    /// The script behind an interpreter, or the program itself.
    static func works(_ program: String, _ args: [String]) -> (path: String, script: Bool) {
        let base = (program as NSString).lastPathComponent; guard Namer.language(base) != nil else { return (program, false) }
        return args.dropFirst().first { !$0.hasPrefix("-") }.map { ($0, true) } ?? (program, false)
    }
}

final class Jobs {
    static let shared = Jobs()
    private(set) var list: [Job] = [], known = false
    var onChange: [() -> Void] = []
    /// Replaced by a stand-in when testing.
    static var tool = "/bin/launchctl"
    static var folders: [(Job.Home, String)] = [(.mine, NSHomeDirectory() + "/Library/LaunchAgents"), (.everyone, "/Library/LaunchAgents"), (.system, "/Library/LaunchDaemons")]
    private let queue = DispatchQueue(label: "engine.jobs", qos: .utility), user = "gui/\(getuid())"
    private var busy = false, again = false, asked = -1e9

    /// Looks again, at most every five seconds. The first time what can be read at once is shown at once.
    func refresh(force: Bool = false) {
        let t = CACurrentMediaTime(); if busy { again = again || force; return }; if !force && t - asked < 5 { return }; busy = true; asked = t; let first = !known
        queue.async { [self] in
            func show(_ l: [Job], _ done: Bool) { DispatchQueue.main.async { [self] in list = l; known = known || done; if done { busy = false }; onChange.forEach { $0() }; if done && again { again = false; refresh(force: true) } } }
            if first { show(read(quick: true), false) }; show(read(quick: false), true)
        }
    }
    /// The job that will start a process again as soon as it ends, if there is one.
    func keeper(of pid: Int32) -> Job? { list.first { $0.pid == pid && $0.comesBack } }

    // MARK: Asking launchd

    struct Told { var pid: Int32 = 0, runs = 0, code: Int32 = 0, signal: Int32 = 0, group: UInt64 = 0, path = "", parent = "", managed = false, program = "", log = "" }
    static func ask(_ args: [String], _ status: UnsafeMutablePointer<Int32>? = nil) -> String {
        let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = out; p.standardError = status == nil ? FileHandle.nullDevice : out; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { status?.pointee = -1; return error.localizedDescription }; let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); status?.pointee = p.terminationStatus; return String(decoding: d, as: UTF8.self)
    }
    /// What `launchctl print <domain>` says: each job with its process, and those that were turned off.
    static func services(_ s: String) -> (on: [String: (pid: Int32, status: String)], off: Set<String>) {
        var on: [String: (pid: Int32, status: String)] = [:], off = Set<String>(), part = ""
        for l in s.split(separator: "\n") {
            if l.hasSuffix("= {") { part = l.trimmingCharacters(in: .whitespaces); continue }; if l.trimmingCharacters(in: .whitespaces) == "}" { part = ""; continue }
            if part == "services = {" { let f = l.split(whereSeparator: \.isWhitespace); if f.count >= 3, let p = Int32(f[0]) { on[f[2...].joined(separator: " ")] = (p, String(f[1])) } }
            else if part == "disabled services = {", let r = l.range(of: "\" => ") { let v = l[r.upperBound...]; if v == "disabled" || v == "true" { off.insert(l[..<r.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))) } }
        }
        return (on, off)
    }
    /// What `launchctl print <domain>/<label>` says about one of them. Only lines at the first level count; the rest is detail.
    static func told(_ s: String) -> Told {
        var t = Told(), inside = ""
        for l in s.split(separator: "\n") {
            if l.hasPrefix("\t") && !l.hasPrefix("\t\t") { if l.hasSuffix("= {") { inside = String(l.dropFirst()) } else if l == "\t}" { inside = "" } }
            guard let r = l.range(of: " = ") else { continue }; let k = l[..<r.lowerBound].trimmingCharacters(in: .whitespaces), v = String(l[r.upperBound...])
            if inside == "resource coalition = {" && k == "ID" { t.group = UInt64(v) ?? 0 }; if !inside.isEmpty || l.hasPrefix("\t\t") { continue }
            switch k {
            case "path": t.path = v
            case "pid": t.pid = Int32(v) ?? 0
            case "runs": t.runs = Int(v) ?? 0
            case "last exit code": t.code = Int32(v.split(separator: ":").first ?? "") ?? 0
            case "last terminating signal": t.signal = Int32(v.split(separator: " ").last ?? "") ?? 0
            case "parent bundle identifier": t.parent = v
            case "managed_by": t.managed = v.contains("ServiceManagement")
            case "program": t.program = v
            case "stdout path": t.log = v
            default: break
            }
        }
        return t
    }

    // MARK: Reading, on the queue

    private var files: [String: (stamp: Date, job: Job?)] = [:], heard: [String: (at: Double, key: String, told: Told)] = [:], names: [String: String] = [:], homes: [String: String] = [:]

    private func read(quick: Bool) -> [Job] {
        let now = CACurrentMediaTime(), mine = Jobs.services(Jobs.ask(["print", user])), system = Jobs.services(Jobs.ask(["print", "system"])); var out: [Job] = [], seen = Set<String>()
        func tell(_ place: String, _ r: (pid: Int32, status: String)) -> Told? {
            let key = "\(r.pid) \(r.status)"; if let h = heard[place], h.key == key, now - h.at < 30 || quick { return h.told }; if quick { return nil }
            let t = Jobs.told(Jobs.ask(["print", place])); heard[place] = (now, key, t); return t
        }
        /// Each question takes a moment, so four are asked at a time.
        func hear(_ all: [(place: String, r: (pid: Int32, status: String))]) {
            if quick { return }; let open = all.filter { a in !(heard[a.place].map { $0.key == "\(a.r.pid) \(a.r.status)" && now - $0.at < 30 } ?? false) }; if open.count < 2 { return }
            var said = [Told?](repeating: nil, count: open.count); let lock = NSLock(), lanes = 4
            DispatchQueue.concurrentPerform(iterations: lanes) { k in for i in stride(from: k, to: open.count, by: lanes) { let t = Jobs.told(Jobs.ask(["print", open[i].place])); lock.lock(); said[i] = t; lock.unlock() } }
            for (i, a) in open.enumerated() { if let t = said[i] { heard[a.place] = (now, "\(a.r.pid) \(a.r.status)", t) } }
        }
        func take(_ j: inout Job, _ t: Told) { j.runs = t.runs; j.code = t.code; j.signal = t.signal; j.group = t.group; if j.program.isEmpty { j.program = t.program }; if j.logs.isEmpty, !t.log.isEmpty { j.logs = [t.log] } }
        var wanted = mine.on.filter { !$0.key.hasPrefix("com.apple.") && !$0.key.hasPrefix("application.") }.map { (place: user + "/" + $0.key, r: $0.value) }
        for f in (try? FileManager.default.contentsOfDirectory(atPath: Jobs.folders.last!.1)) ?? [] where f.hasSuffix(".plist") { if let j = file(Jobs.folders.last!.1 + "/" + f, .system), let r = system.on[j.label] { wanted.append((place: "system/" + j.label, r: r)) } }
        hear(wanted)
        for (home, dir) in Jobs.folders {
            for f in ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted() where f.hasSuffix(".plist") {
                guard var j = file(dir + "/" + f, home) else { continue }; let d = home == .system ? system : mine, place = (home == .system ? "system" : user) + "/" + j.label; seen.insert(j.label)
                j.off = d.off.contains(j.label); if let r = d.on[j.label] { j.loaded = true; j.pid = r.pid; if let t = tell(place, r) { take(&j, t) } }; out.append(j)
            }
        }
        for (label, r) in mine.on where !seen.contains(label) && !label.hasPrefix("com.apple.") && !label.hasPrefix("application.") {
            guard let t = tell(user + "/" + label, r), !t.path.hasPrefix("/System/") else { continue }
            var j = t.path.hasPrefix("/") ? file(t.path, .app) ?? Job() : Job(); j.label = label; j.loaded = true; j.pid = r.pid; take(&j, t)
            if !t.path.hasPrefix("/") { j.home = t.managed ? .app : .passing; j.when.first = true }; if j.home == .app, !t.parent.isEmpty { j.bundle = home(of: t.parent) }; dress(&j); out.append(j)
        }
        for (n, p) in LoginItems.read() {
            var j = Job(); j.home = .login; j.label = n; j.file = p; j.program = p; j.bundle = p; j.name = n; j.when.first = true; j.loaded = true
            j.pid = NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == p }?.processIdentifier ?? 0; if j.pid > 0 { j.group = er_job_of(j.pid); j.runs = 1 }; j.gone = !Guarded.contains(p) && access(p, F_OK) != 0; out.append(j)
        }
        return out
    }
    private func file(_ path: String, _ home: Job.Home) -> Job? {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast; if let f = files[path], f.stamp == stamp { return f.job.map { j in var k = j; look(&k); return k } }
        var out: Job?
        if let d = FileManager.default.contents(atPath: path), let x = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any], let label = x["Label"] as? String {
            var j = Job(); j.label = label; j.home = home; j.file = path; j.args = x["ProgramArguments"] as? [String] ?? []; j.program = x["Program"] as? String ?? j.args.first ?? ""; j.when = Timetable(x); j.folder = x["WorkingDirectory"] as? String ?? ""
            if let b = x["BundleProgram"] as? String, let r = path.range(of: ".app/") { j.program = path[..<r.upperBound] + b }
            for k in ["StandardOutPath", "StandardErrorPath"] { if let p = x[k] as? String, p != "/dev/null", !j.logs.contains(p) { j.logs.append((p as NSString).expandingTildeInPath) } }
            let whose = x["AssociatedBundleIdentifiers"] as? [String] ?? (x["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
            j.bundle = whose.lazy.map { self.home(of: $0) }.first { !$0.isEmpty } ?? ""; if j.bundle.isEmpty { j.bundle = Namer.outerBundle(j.program) }
            dress(&j); look(&j); out = j
        }
        files[path] = (stamp, out); return out
    }
    /// Whether what it should start is still there. Folders macOS guards are left alone, as asking there would bring up a question.
    private func look(_ j: inout Job) { let w = Job.works(j.program, j.args); j.gone = [j.program, w.path].contains { $0.hasPrefix("/") && !Guarded.contains($0) && access($0, F_OK) != 0 } }
    private func home(of id: String) -> String { if let h = homes[id] { return h }; let h = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path ?? ""; homes[id] = h; return h }
    private func dress(_ j: inout Job) {
        let short = Job.short(j.label), w = Job.works(j.program, j.args), base = (w.path as NSString).lastPathComponent, tool = (j.program as NSString).lastPathComponent
        if !j.bundle.isEmpty { j.name = Namer.name(ofBundle: j.bundle, &names); j.detail = short == j.name ? "" : short; return }
        j.name = short; j.detail = w.script ? base : tool == short ? "" : tool == "caffeinate" ? Namer.purpose(tool, j.args) : tool
        j.glyph = w.script ? (Namer.language(tool) == "Shell" ? "terminal" : "curlybraces") : "terminal"
    }
}

/// The apps in System Settings under "Open at Login". The call is old, but the only one that answers without asking the user first.
enum LoginItems {
    private typealias Create = @convention(c) (CFAllocator?, CFString, CFTypeRef?) -> Unmanaged<CFTypeRef>?
    private typealias Copy = @convention(c) (CFTypeRef, UnsafeMutablePointer<UInt32>?) -> Unmanaged<CFArray>?
    private typealias Name = @convention(c) (CFTypeRef) -> Unmanaged<CFString>?
    private typealias Place = @convention(c) (CFTypeRef, UInt32, UnsafeMutableRawPointer?) -> Unmanaged<CFURL>?
    private static let all = UnsafeMutableRawPointer(bitPattern: -2)                      // everything already loaded
    private static func call<T>(_ n: String, _ t: T.Type) -> T? { dlsym(all, n).map { unsafeBitCast($0, to: t) } }
    static func read() -> [(name: String, path: String)] {
        guard let create = call("LSSharedFileListCreate", Create.self), let copy = call("LSSharedFileListCopySnapshot", Copy.self), let name = call("LSSharedFileListItemCopyDisplayName", Name.self), let place = call("LSSharedFileListItemCopyResolvedURL", Place.self),
              let key = dlsym(all, "kLSSharedFileListSessionLoginItems")?.assumingMemoryBound(to: CFString.self).pointee, let l = create(nil, key, nil)?.takeRetainedValue() else { return [] }
        var seed: UInt32 = 0; return ((copy(l, &seed)?.takeRetainedValue() as? [CFTypeRef]) ?? []).compactMap { i in
            guard let u = place(i, 3, nil)?.takeRetainedValue() as URL? else { return nil }                                      // 3: without a window, without connecting a disk
            let n = name(i)?.takeRetainedValue() as String? ?? u.deletingPathExtension().lastPathComponent; return (n.hasSuffix(".app") ? String(n.dropLast(4)) : n, u.path)
        }
    }
    static func open() { if let u = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") { NSWorkspace.shared.open(u) } }
}

// MARK: Changing them

extension Act {
    /// Only what belongs to this user can be changed without an administrator.
    static func canTurn(_ j: Job) -> Bool { [.mine, .everyone, .app].contains(j.home) && !j.label.isEmpty }
    static func canRun(_ j: Job) -> Bool { j.home != .system && j.home != .login && j.loaded && !j.off && j.pid == 0 && !j.gone }
    private static func place(_ j: Job) -> String { j.home == .system ? "system" : "gui/\(getuid())" }
    /// What launchctl is asked to do. Every word is an argument of its own, so that no name can turn into a command.
    static func steps(_ j: Job, on: Bool) -> [[String]] {
        let d = place(j), n = d + "/" + j.label; return on ? [["enable", n]] + (j.file.isEmpty || j.loaded ? [] : [["bootstrap", d, j.file]]) : [["disable", n]] + (j.loaded ? [["bootout", n]] : [])
    }
    static func turn(_ j: Job, from w: NSWindow?) {
        guard canTurn(j), let w else { NSSound.beep(); return }; if j.off { work(steps(j, on: true), "\(j.name) could not be turned on", w); return }
        let a = NSAlert(); a.messageText = "Turn off \(j.name)?"; let s = j.starts, when = s.prefix(1).lowercased() + s.dropFirst()
        a.informativeText = "\(j.label) runs \(when). " + (j.pid > 0 ? "It is running now and will be stopped. " : "") + "It will not start again until you turn it on here. Nothing is deleted."
        a.addButton(withTitle: "Turn Off"); a.addButton(withTitle: "Cancel"); a.beginSheetModal(for: w) { r in if r == .alertFirstButtonReturn { work(steps(j, on: false), "\(j.name) could not be turned off", w) } }
    }
    static func run(_ j: Job, from w: NSWindow?) {
        guard canRun(j), let w else { NSSound.beep(); return }; let a = NSAlert(); a.messageText = "Run \(j.name) now?"; a.informativeText = "This starts it once, outside its timetable:\n\n\(j.command)"
        a.addButton(withTitle: "Run Now"); a.addButton(withTitle: "Cancel"); a.beginSheetModal(for: w) { r in if r == .alertFirstButtonReturn { work([["kickstart", place(j) + "/" + j.label]], "\(j.name) could not be started", w) } }
    }
    private static func work(_ steps: [[String]], _ failed: String, _ w: NSWindow) {
        DispatchQueue.global(qos: .userInitiated).async {
            var said = ""; for s in steps { var r: Int32 = 0; let t = Jobs.ask(s, &r); if r != 0 && r != 36 && r != 37 { said = t.trimmingCharacters(in: .whitespacesAndNewlines); break } }          // 36 and 37: it is already on its way
            DispatchQueue.main.async {
                Jobs.shared.refresh(force: true); AppControl.shared.sampler.now(); DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Jobs.shared.refresh(force: true) }
                if !said.isEmpty { let a = NSAlert(); a.messageText = failed; a.informativeText = said; if w.attachedSheet == nil { a.beginSheetModal(for: w) } }
            }
        }
    }
}
