//  Namer.swift
//  Works out who a process really is: the script behind an interpreter, the app behind a helper,
//  the job a macOS service does. Runs once per process, on the sampling queue.

import EngineC
import AppKit
import UniformTypeIdentifiers

struct Identity: Codable {
    enum Kind: Codable { case kernel, app, helper, service, system, script, tool }
    var name = "", detail = "", kind = Kind.tool
    var path = "", args: [String] = [], user = "", folder = ""
    var cwd = ""                             // where it was working when first seen
    var bundle = ""                          // outermost app bundle
    var icon = ""                            // the same, when it has an icon worth showing
    var responsible: Int32 = 0
    var groupKey = "", groupName = ""
    var glyph = "terminal"
    var about = ""
    /// Where it works, unless that is one of the places macOS starts everything.
    var place: String { cwd.isEmpty || cwd == "/" || cwd.hasPrefix("/private/var/") || cwd.hasPrefix("/System") || cwd.contains("/Containers/") ? folder : cwd }
}

final class Namer {
    private var users: [UInt32: String] = [:], names: [String: String] = [:]
    private let capacity = 1 << 20
    private lazy var buf = UnsafeMutablePointer<CChar>.allocate(capacity: capacity)
    private let home = NSHomeDirectory()

    func identify(_ p: er_proc) -> Identity {
        var id = Identity()
        let comm = string(p.comm)
        id.user = user(p.uid)
        if p.pid == 0 { return finish(&id, name: "kernel_task", detail: "", kind: .kernel, key: "kernel", group: "kernel_task", glyph: "cpu", base: "kernel_task") }
        if er_proc_path(p.pid, buf, 4096) > 0 { id.path = String(cString: buf) }
        if er_proc_cwd(p.pid, buf, 2048) > 0 { id.cwd = String(cString: buf) }
        if p.flags & UInt32(ER_ZOMBIE) != 0 { return finish(&id, name: comm.isEmpty ? "ended process" : comm, detail: "ended, waiting to be cleared", kind: .tool, key: "ended", group: "Ended processes", glyph: "xmark.circle", base: "") }
        id.args = arguments(p.pid)
        id.responsible = er_responsible(p.pid)
        let base = id.path.isEmpty ? comm : (id.path as NSString).lastPathComponent
        var bundle = Namer.outerBundle(id.path)
        if bundle.hasSuffix("/Xcode.app"), id.path.contains("/Contents/Developer/"), !id.path.dropFirst(bundle.count).contains(".app/") { bundle = "" }   // git, clang and friends

        // Interpreters first: their own bundle (Python.app) says nothing about what they do.
        if let lang = Namer.language(base) { return script(&id, lang, base, p) }

        let system = id.path.hasPrefix("/System/") || id.path.hasPrefix("/usr/libexec/") || id.path.hasPrefix("/usr/sbin/") || id.path.hasPrefix("/sbin/") || id.path.hasPrefix("/Library/Apple/")
        let known = Knowledge.table[base]

        if let web = Namer.webkit[base] {
            let app = appBehind(id.responsible) ?? Namer.name(ofBundle: "/Applications/Safari.app", &names)
            id.bundle = bundlePath(id.responsible)
            return finish(&id, name: web, detail: "for " + app, kind: .helper, key: "app:" + app, group: app, glyph: "globe", base: base)
        }

        if !bundle.isEmpty {
            let app = Namer.name(ofBundle: bundle, &names); id.bundle = bundle
            let main = id.path.hasPrefix(bundle + "/Contents/MacOS/") && !id.path.dropFirst(bundle.count + 1).contains(".app/")
            let inSystemLibrary = bundle.hasPrefix("/System/Library/")
            if id.path.hasPrefix("/System/") && id.path.contains(".appex/") {
                return finish(&id, name: Namer.spaced(base), detail: "extension of " + app, kind: .system, key: "sys:" + Knowledge.widgets, group: Knowledge.widgets, glyph: "", base: base)
            }
            if inSystemLibrary && !(known?.family.isEmpty ?? false) && !bundle.contains("/CoreServices/Applications/") {
                let family = known?.family ?? Knowledge.other
                return finish(&id, name: main ? app : base, detail: "", kind: .system, key: "sys:" + family, group: family, glyph: "", base: base)
            }
            if main && Namer.name(ofBundle: Namer.innerBundle(id.path), &names) == app {
                return finish(&id, name: app, detail: appDetail(id.cwd, id.args), kind: .app, key: "app:" + app, group: app, glyph: "app", base: base)
            }
            let (n, role) = Namer.role(base, id.args)
            return finish(&id, name: n, detail: role ?? (id.path.contains(".xpc/") ? "service of \(app)" : Namer.condensed(id.args)), kind: .helper, key: "app:" + app, group: app, glyph: "app", base: base)
        }

        if system || (p.uid != 0 && p.uid < 500) {
            // An Apple service working for an app counts towards that app.
            if id.path.contains(".xpc/"), known == nil, id.responsible != p.pid, let app = appBehind(id.responsible) {
                id.bundle = bundlePath(id.responsible)
                return finish(&id, name: Namer.spaced(base), detail: "for \(app)", kind: .service, key: "app:" + app, group: app, glyph: "app", base: base)
            }
            if known?.family.isEmpty ?? false { return finish(&id, name: base, detail: "", kind: .system, key: "sys:" + base, group: base, glyph: base == "WindowServer" ? "macwindow" : "gearshape", base: base) }
            let family = known?.family ?? (id.path.contains(".appex/") ? Knowledge.widgets : Knowledge.other)
            return finish(&id, name: base, detail: "", kind: .system, key: "sys:" + family, group: family, glyph: "", base: base)
        }
        if let f = known?.family, !f.isEmpty { return finish(&id, name: comm.hasPrefix("sshd-session") ? "sshd-session" : base, detail: Namer.condensed(id.args), kind: .system, key: "sys:" + f, group: f, glyph: "", base: base) }

        var name = base.isEmpty ? comm : base
        // Some tools rewrite their own title, as in "sshd-session: name@ttys001".
        if name.isEmpty, let a = id.args.first { name = (a as NSString).lastPathComponent }
        // Versioned installs such as .../claude/versions/2.1.354
        if let f = name.first, f.isNumber, !comm.isEmpty { name = (id.args.first.map { ($0 as NSString).lastPathComponent }).flatMap { $0.first?.isNumber == false ? $0 : nil } ?? comm }
        id.folder = projectFolder(id.cwd, nil)
        return finish(&id, name: name, detail: Namer.purpose(name, id.args), kind: .tool, key: "tool:" + name, group: name, glyph: Namer.toolGlyph[name] ?? "terminal", base: name)
    }

    private func finish(_ id: inout Identity, name: String, detail: String, kind: Identity.Kind, key: String, group: String, glyph: String, base: String) -> Identity {
        id.name = name; id.detail = detail; id.kind = kind; id.groupKey = key; id.groupName = group
        id.glyph = glyph.isEmpty ? Knowledge.glyphs[group] ?? "gearshape" : glyph
        if [.app, .helper, .service].contains(kind), !id.bundle.isEmpty { if hasIcon(id.bundle) { id.icon = id.bundle } else { id.glyph = Namer.toolGlyph[group.lowercased()] ?? "app" } }
        id.about = Knowledge.table[base]?.text ?? ""
        return id
    }

    private var drawn: [String: Bool] = [:]
    /// Command-line programs wrapped in a bundle often come without a picture of their own.
    private func hasIcon(_ bundle: String) -> Bool {
        if let k = drawn[bundle] { return k }
        if Guarded.contains(bundle) { guard let a = Guarded.app(bundle) else { return false }; let k = Guarded.hasPicture(a); drawn[bundle] = k; return k }
        let d = NSDictionary(contentsOfFile: bundle + "/Contents/Info.plist"), k = d == nil || d!["CFBundleIconFile"] != nil || d!["CFBundleIconName"] != nil || d!["CFBundleIcons"] != nil
        drawn[bundle] = k; return k
    }

    // MARK: Scripts

    private func script(_ id: inout Identity, _ lang: String, _ base: String, _ p: er_proc) -> Identity {
        let shell = lang == "Shell"
        var i = 1, script = "", inline = "", module = false
        let a = id.args
        let skipsNext: Set<String> = lang == "Python" ? ["-W", "-X", "-Q"] : lang == "Node" ? ["-r", "--require", "--import", "--loader", "--experimental-loader", "-C", "--conditions", "--title"] : lang == "Java" ? ["-cp", "-classpath", "--class-path", "--module-path", "-p", "--add-modules", "--add-exports", "--add-opens", "--add-reads", "--patch-module", "--limit-modules", "--upgrade-module-path"] : shell ? ["-o", "+o", "--rcfile", "--init-file"] : lang == "Ruby" || lang == "Perl" ? ["-I", "-r"] : []
        while i < a.count {
            let x = a[i]
            if lang == "Python" && x == "-m", i + 1 < a.count { script = a[i + 1]; module = true; break }
            if lang == "Java" && (x == "-jar" || x == "-m"), i + 1 < a.count { script = a[i + 1]; break }
            if shell && x.hasPrefix("-") && !x.hasPrefix("--") && x.contains("c") { inline = a[(i + 1)...].first { !$0.hasPrefix("-") } ?? ""; break }
            if !shell && ["-c", "-e", "--eval", "-p", "--print"].contains(x) { inline = i + 1 < a.count ? a[i + 1] : ""; break }
            if skipsNext.contains(x) { i += 2; continue }
            if x.hasPrefix("-") { i += 1; continue }
            script = x; break
        }
        if lang == "Deno" || lang == "Bun", ["run", "x", "test"].contains(script), i + 1 < a.count { script = a[(i + 1)...].first { !$0.hasPrefix("-") } ?? script }
        if !script.isEmpty {
            var name = module ? script : (script as NSString).lastPathComponent
            if lang == "Java", !script.hasSuffix(".jar"), let l = script.split(separator: ".").last { name = String(l) }
            let parts = script.split(separator: "/").map(String.init)
            if let k = parts.lastIndex(of: "node_modules"), k + 1 < parts.count {
                let pkg = parts[k + 1] == ".bin" ? (k + 2 < parts.count ? parts[k + 2] : name) : parts[k + 1].hasPrefix("@") && k + 2 < parts.count ? parts[k + 2] : parts[k + 1]
                name = pkg
            }
            if ["npm", "npx", "pnpm", "yarn", "npm-cli.js", "npx-cli.js"].contains(name) {
                let rest = a.dropFirst(i + 1).joined(separator: " "); name = name.replacingOccurrences(of: "-cli.js", with: "") + (rest.isEmpty ? "" : " " + String(rest.prefix(40)))
            }
            id.folder = projectFolder(id.cwd, script.hasPrefix("/") ? script : nil)
            let where_ = id.folder.isEmpty ? "" : (id.folder as NSString).lastPathComponent
            let k = Knowledge.table[name]?.text
            id.about = ""
            var out = finish(&id, name: name, detail: where_.isEmpty ? lang : "\(lang), \(where_)", kind: .script, key: "tool:" + name, group: name, glyph: shell ? "terminal" : "curlybraces", base: name)
            out.about = k ?? "\(Namer.article(lang)) \(module ? "module" : "script")\(where_.isEmpty ? "" : " running in \(where_)")."
            return out
        }
        id.folder = projectFolder(id.cwd, nil)
        // Some rewrite their own title and leave nothing else to go by: Raycast's helper is Node calling itself "Raycast Backend".
        let app = id.responsible == p.pid ? nil : appBehind(id.responsible)
        if inline.isEmpty, !shell, let t = a.first?.trimmingCharacters(in: .whitespaces), !t.isEmpty, !t.hasPrefix("-"), Namer.language((t as NSString).lastPathComponent) == nil {
            if app != nil { id.bundle = bundlePath(id.responsible) }
            var out = finish(&id, name: t, detail: lang, kind: app == nil ? .script : .helper, key: app.map { "app:" + $0 } ?? "tool:" + t, group: app ?? t, glyph: "curlybraces", base: t)
            out.about = "\(Namer.article(lang)) program" + (app.map { " that works for \($0)." } ?? "."); return out
        }
        let exe = base.lowercased().hasPrefix("python") ? "python" : base
        let login = a.first?.hasPrefix("-") ?? false
        if inline.hasPrefix("source "), let r = inline.range(of: " eval '") {                                   // a tool that sets the scene before running the real command
            inline = String(inline[r.upperBound...]); if let e = inline.lastIndex(of: "'") { inline = String(inline[..<e]) }
            inline = inline.replacingOccurrences(of: "'\"'\"'", with: "'").replacingOccurrences(of: "'\\''", with: "'")
        }
        let detail = inline.isEmpty ? (shell ? (login ? "login shell" : "") : app.map { "for " + $0 } ?? "") : Namer.shorten(Namer.masked(inline.replacingOccurrences(of: home, with: "~").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)), 120)
        var out = finish(&id, name: exe, detail: detail, kind: shell ? .tool : .script, key: "tool:" + exe, group: exe, glyph: shell ? "terminal" : "curlybraces", base: exe)
        out.about = shell ? "A command-line shell. It runs the commands you type, or a script." : inline.isEmpty ? "\(lang) with nothing but its prompt." : "\(lang) running a snippet given on the command line."
        return out
    }

    static func language(_ base: String) -> String? {
        let b = base.lowercased()
        if b.hasPrefix("python") && b.dropFirst(6).allSatisfy({ $0.isNumber || $0 == "." || $0 == "w" || $0 == "t" }) { return "Python" }
        if b.hasPrefix("perl") && b.dropFirst(4).allSatisfy({ $0.isNumber || $0 == "." }) { return "Perl" }
        if b.hasPrefix("ruby") && b.dropFirst(4).allSatisfy({ $0.isNumber || $0 == "." }) { return "Ruby" }
        return ["node": "Node", "nodejs": "Node", "bun": "Bun", "deno": "Deno", "php": "PHP", "java": "Java", "osascript": "AppleScript", "lua": "Lua", "rscript": "R",
                "bash": "Shell", "zsh": "Shell", "sh": "Shell", "dash": "Shell", "fish": "Shell", "tcsh": "Shell", "ksh": "Shell"][b]
    }
    private static func article(_ lang: String) -> String { lang == "AppleScript" ? "An AppleScript" : "A " + lang }

    /// The folder a tool is working in, unless that says nothing.
    private func projectFolder(_ cwd: String, _ script: String?) -> String {
        if !cwd.isEmpty && cwd != "/" && cwd != home && !cwd.hasPrefix("/private/var/") && !cwd.hasPrefix("/System") { return cwd }
        guard let s = script else { return "" }
        var d = (s as NSString).deletingLastPathComponent
        if ["bin", "scripts", "src", "dist", "lib", "build", ".bin"].contains((d as NSString).lastPathComponent) { d = (d as NSString).deletingLastPathComponent }
        return d == home || d == "/" ? "" : d
    }

    // MARK: Helpers of apps

    static let webkit = ["com.apple.WebKit.WebContent": "Web page", "com.apple.WebKit.Networking": "Web networking", "com.apple.WebKit.GPU": "Web graphics", "Safari Web Content": "Web page"]
    static let toolGlyph = ["ffmpeg": "film", "ffprobe": "film", "ssh": "network", "git": "arrow.triangle.branch", "ollama": "sparkles", "claude": "sparkles", "codex": "sparkles", "caffeinate": "cup.and.saucer", "sleep": "moon.zzz"]

    /// Chromium-based apps say what each helper does on its command line.
    static func role(_ base: String, _ args: [String]) -> (String, String?) {
        var name = base
        if let open = base.range(of: " (") { name = String(base[..<open.lowerBound]) }
        func value(_ flag: String) -> String? { args.first { $0.hasPrefix(flag) }.map { String($0.dropFirst(flag.count)) } }
        guard let type = value("--type=") else {
            if base.contains("crashpad") { return (base, "waits for crashes") }
            return (name, base != name ? base[base.range(of: " (")!.upperBound...].replacingOccurrences(of: ")", with: "").lowercased() : nil)
        }
        switch type {
        case "renderer": return (name, args.contains("--extension-process") ? "extension" : "page or window")
        case "gpu-process": return (name, "graphics")
        case "crashpad-handler": return (name, "waits for crashes")
        case "utility":
            let sub = value("--utility-sub-type=") ?? ""
            let map = ["network.mojom.NetworkService": "network", "storage.mojom.StorageService": "storage", "audio.mojom.AudioService": "sound", "video_capture.mojom.VideoCaptureService": "camera",
                       "node.mojom.NodeService": "background code", "data_decoder.mojom.DataDecoderService": "data decoding", "media.mojom.MediaFoundationService": "media", "printing.mojom.PrintCompositor": "printing",
                       "on_device_model.mojom.OnDeviceModelService": "on-device model", "proxy_resolver.mojom.ProxyResolverFactory": "proxy lookup", "passage_embeddings.mojom.PassageEmbeddingsService": "history search"]
            return (name, map[sub] ?? (sub.split(separator: ".").last.map { spaced(String($0)).lowercased().replacingOccurrences(of: " service", with: "") } ?? "helper"))
        default: return (name, type.replacingOccurrences(of: "-", with: " "))
        }
    }

    // MARK: Paths and names

    static func outerBundle(_ path: String) -> String {
        guard let r = path.range(of: ".app/") else { return "" }
        return String(path[..<path.index(before: r.upperBound)])
    }
    static func innerBundle(_ path: String) -> String {
        guard let r = path.range(of: ".app/", options: .backwards) else { return "" }
        return String(path[..<path.index(before: r.upperBound)])
    }
    static func name(ofBundle b: String, _ cache: inout [String: String]) -> String {
        if let n = cache[b] { return n }
        var n = Guarded.contains(b) ? Guarded.app(b)?.localizedName ?? "" : FileManager.default.displayName(atPath: b)
        if n.hasSuffix(".app") { n = String(n.dropLast(4)) }
        if n.isEmpty { n = ((b as NSString).lastPathComponent as NSString).deletingPathExtension }
        cache[b] = n; return n
    }
    private func bundlePath(_ pid: Int32) -> String { er_proc_path(pid, buf, 4096) > 0 ? Namer.outerBundle(String(cString: buf)) : "" }
    private func appBehind(_ pid: Int32) -> String? {
        let b = bundlePath(pid); if b.isEmpty || (b.hasPrefix("/System/Library/") && !b.contains("/CoreServices/Applications/") && !b.hasSuffix("/Finder.app")) { return nil }
        return Namer.name(ofBundle: b, &names)
    }
    /// "WeatherWidget" becomes "Weather Widget"; reverse-DNS names lose their prefix.
    static func spaced(_ s: String) -> String {
        if s.hasPrefix("com.apple.") { return String(s.dropFirst(10)) }
        var out = ""; var prev: Character = " "
        for (i, ch) in s.enumerated() {
            let next = s.index(s.startIndex, offsetBy: i + 1, limitedBy: s.endIndex).flatMap { $0 < s.endIndex ? s[$0] : nil }
            if ch.isUppercase && (prev.isLowercase || (prev.isUppercase && (next?.isLowercase ?? false))) { out.append(" ") }
            out.append(ch == "_" ? " " : ch); prev = ch
        }
        return out
    }
    private func user(_ uid: UInt32) -> String {
        if let u = users[uid] { return u }
        let n = getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? String(uid); users[uid] = n; return n
    }

    // MARK: Arguments

    private func arguments(_ pid: Int32) -> [String] {
        var argc: Int32 = 0; let n = Int(er_proc_args(pid, buf, Int32(capacity), &argc))
        guard n > 0, argc > 0 else { return [] }
        return Namer.split(buf, n, Int(argc), environment: false).args
    }
    /// The raw block is: path, padding, arguments, environment, each ended by a zero.
    static func split(_ b: UnsafeMutablePointer<CChar>, _ n: Int, _ argc: Int, environment: Bool = true) -> (args: [String], env: [String]) {
        var i = 0; while i < n && b[i] != 0 { i += 1 }; while i < n && b[i] == 0 { i += 1 }
        var out: [String] = [], env: [String] = []
        while i < n && (environment || out.count < argc) {
            let j = memchr(b + i, 0, n - i).map { UnsafeMutablePointer<CChar>(OpaquePointer($0)) - b } ?? n
            let s = String(decoding: UnsafeRawBufferPointer(start: b + i, count: j - i), as: UTF8.self)
            if out.count < argc { out.append(s) } else if s.isEmpty { break } else { env.append(s) }
            i = j + 1
        }
        return (out, env)
    }
    /// Arguments short enough to read beside a name.
    static func condensed(_ args: [String]) -> String { line(args, tail) }
    /// The arguments one after the other, no further than anybody will read.
    private static func line(_ args: [String], _ each: (String) -> String) -> String {
        var out = "", hide = false, more = false
        for (i, a) in args.dropFirst().enumerated() {
            if out.utf8.count > 520 { more = true; break }; if i > 0 { out += " " }
            if a.utf8.count > 3000 { out += mask(String(a.prefix(1000)), &hide); more = true; break }; out += each(mask(a, &hide))      // a whole program written into one argument: its start will do
        }
        out = shorten(out.utf8.contains(10) ? out.replacingOccurrences(of: "\n", with: " ") : out, 120); return more && !out.hasSuffix("…") ? out + "…" : out
    }
    /// A path shrinks to its last part. Snippets of code that happen to hold a slash are left alone.
    private static func tail(_ s: String) -> String {
        guard s.utf8.contains(47) else { return s }; var a: UInt8 = 0, b: UInt8 = 0, quoted = false       // the last two characters gone by
        for c in s.utf8 {
            switch c { case 123, 125, 124, 36, 59, 60, 62: return s; case 47 where a == 47 && b == 58: return s; case 32, 34, 39, 40, 41, 42: quoted = true; default: break }; b = a; a = c      // {}|$;<> or :// and "'()* or a space
        }
        let clear = s.hasPrefix("/") || s.hasPrefix("./") || s.hasPrefix("../") || s.hasPrefix("~/")
        return clear || !quoted ? (s as NSString).lastPathComponent : s
    }
    /// For apps: only the files and scripts they were opened with.
    static func files(_ args: [String]) -> String {
        let a = args.dropFirst().filter { x in
            guard !x.hasPrefix("-"), !x.contains("://"), !x.contains("{"), !x.contains("="), let dot = x.lastIndex(of: ".") else { return false }
            let ext = x[x.index(after: dot)...]; return ext.count >= 1 && ext.count <= 6 && ext.first!.isLetter && ext.allSatisfy { $0.isLetter || $0.isNumber }
        }.prefix(3).map { ($0 as NSString).lastPathComponent }
        return shorten(a.joined(separator: ", "), 100)
    }
    /// The files an app was opened with, or the folder a command-line app works in.
    private func appDetail(_ cwd: String, _ args: [String]) -> String {
        let f = Namer.files(args); if !f.isEmpty { return f }
        let d = projectFolder(cwd, nil); return d.isEmpty || d.contains("/Containers/") || d.contains("/Library/") ? "" : "in " + (d as NSString).lastPathComponent
    }
    /// What a well-known tool is busy with, read from its arguments.
    static func purpose(_ name: String, _ args: [String]) -> String {
        func file(_ s: String) -> String { (s as NSString).lastPathComponent }
        switch name {
        case "ssh":
            let takes = Set("BbcDEeFIiJLlmOopQRSWw"); var i = 1, host = "", ports: [String] = []
            while i < args.count {
                let a = args[i]
                if a.hasPrefix("-"), let k = a.dropFirst().first {
                    let joined = a.count > 2, v = joined ? String(a.dropFirst(2)) : i + 1 < args.count ? args[i + 1] : ""
                    if "LRD".contains(k) { let q = v.split(separator: ":"); ports.append(String(q.first(where: { Int($0) != nil }) ?? q.first ?? "")) }
                    i += takes.contains(k) && !joined ? 2 : 1; continue
                }
                host = String(a.split(separator: "@").last ?? ""); break
            }
            if host.isEmpty { return "" }
            return "to " + host + (ports.isEmpty ? "" : ", carrying port" + (ports.count > 1 ? "s " : " ") + ports.joined(separator: ", "))
        case "ffmpeg", "ffprobe":
            var ins: [String] = []; for (i, a) in args.enumerated() where a == "-i" && i + 1 < args.count { ins.append(file(args[i + 1])) }
            let out = name == "ffmpeg" ? args.last.map(file) ?? "" : ""
            let from = ins.count > 2 ? "\(ins[0]) and \(ins.count - 1) more" : ins.joined(separator: ", ")
            return from.isEmpty ? condensed(args) : out.isEmpty || ins.last == out ? from : from + " to " + (out == "-" || out == "pipe:1" || out == "pipe:" ? "another program" : out)
        case "sleep": return args.count == 2 && Double(args[1]) != nil ? "for " + Fmt.duration(Double(args[1])!) : condensed(args)
        case "awk", "gawk", "sed", "grep", "egrep", "rg", "find", "xargs": return line(args) { $0 }
        case "caffeinate":
            var i = 1; while i < args.count, args[i].hasPrefix("-") { i += args[i] == "-t" || args[i] == "-w" ? 2 : 1 }
            return i < args.count ? "while running " + condensed([""] + args[i...]) : ""
        case "git": return condensed(Array(args.prefix(1)) + (args.dropFirst().first { !$0.hasPrefix("-") && !$0.contains("=") }.map { [$0] } ?? []))
        default:
            if let i = args.firstIndex(of: "-avd"), i + 1 < args.count { return "Android device " + args[i + 1] }
            return condensed(args)
        }
    }
    static func shorten(_ s: String, _ n: Int) -> String { s.utf8.count > n && s.count > n ? String(s.prefix(n)) + "…" : s }
    private static let secret = try! NSRegularExpression(pattern: "(?i)((?:pass(?:word|wd)?|token|secret|api[-_]?key|auth(?:orization)?|bearer|credential)s?[\"']?\\s*[=: ]\\s*[\"']?)([^\\s\"'&]{4,})")
    /// Hides anything that looks like a password or key.
    static func masked(_ s: String) -> String { tells(s) ? secret.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1••••") : s }
    static func masked<S: Sequence>(_ args: S) -> [String] where S.Element == String { var hide = false; return args.map { mask($0, &hide) } }
    private static func mask(_ a: String, _ hide: inout Bool) -> String {
        if hide && !a.hasPrefix("-") { hide = false; return "••••" }
        hide = a.hasPrefix("-") && !a.utf8.contains(61) && ends.contains { e in a.utf8.count >= e.count && zip(a.utf8.suffix(e.count), e).allSatisfy { $0 | 32 == $1 } }
        return masked(a)
    }
    private static let ends = ["pass", "password", "passwd", "token", "secret", "key", "auth"].map { Array($0.utf8) }
    private static let telling = ["pass", "token", "secret", "key", "auth", "bearer", "credential"].map { Array($0.utf8) }
    /// Whether one of those words is in it at all, which for nearly everything it is not. The pattern itself takes far longer to say so.
    private static func tells(_ s: String) -> Bool {
        var s = s; return s.withUTF8 { b in
            for i in 0..<b.count { let c = b[i] | 32; if c != 112 && c != 116 && c != 115 && c != 107 && c != 97 && c != 98 && c != 99 { continue }
                for w in telling where w[0] == c && i + w.count <= b.count { var k = 1; while k < w.count && b[i + k] | 32 == w[k] { k += 1 }; if k == w.count { return true } } }
            return false
        }
    }
}

/// Folders macOS keeps apps out of. To open a file there would put a question on the screen, so whatever is known about the
/// programs that live in them comes from macOS's own list of running apps.
enum Guarded {
    private static let places = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage", "Library/Containers", "Library/Group Containers"].map { NSHomeDirectory() + "/" + $0 + "/" } + ["/Volumes/"]
    static func contains(_ path: String) -> Bool { places.contains { path.hasPrefix($0) } }
    static func app(_ bundle: String) -> NSRunningApplication? { NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == bundle } }
    /// Whether an app has a picture of its own, or only the blank one macOS gives to those without.
    static func hasPicture(_ a: NSRunningApplication) -> Bool { a.icon.flatMap(small).map { $0 != blank } ?? false }
    private static let blank = small(NSWorkspace.shared.icon(for: .applicationBundle))
    private static func small(_ i: NSImage) -> Data? {
        guard let c = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var r = CGRect(x: 0, y: 0, width: 16, height: 16); guard let g = i.cgImage(forProposedRect: &r, context: NSGraphicsContext(cgContext: c, flipped: false), hints: nil) else { return nil }
        c.draw(g, in: CGRect(x: 0, y: 0, width: 16, height: 16)); return c.data.map { Data(bytes: $0, count: 1024) }
    }
}
