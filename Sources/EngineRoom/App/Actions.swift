//  Actions.swift
//  Everything that can be done to a process. Anything that could lose work asks first.

import AppKit
import EngineC

enum Act {
    static func procs(_ e: [Entity]) -> [Proc] { var seen = Set<Int32>(); return e.flatMap { ($0 as? Proc).map { [$0] } ?? ($0 as? AppGroup)?.procs ?? [] }.filter { seen.insert($0.pid).inserted && $0.alive } }
    private static func untouchable(_ p: Proc) -> Bool { p.pid <= 1 }
    private static func endsSession(_ p: Proc) -> Bool { ["WindowServer", "loginwindow"].contains(p.name) }
    static func canQuit(_ e: Entity) -> Bool {
        if let g = e as? AppGroup { return !g.system || (g.procs.count == 1 && !untouchable(g.procs[0])) }
        return (e as? Proc).map { !untouchable($0) } ?? false
    }

    // MARK: Quitting

    static func quit(_ e: [Entity], from window: NSWindow?) {
        let list = e.filter(canQuit), all = procs(list), dir = (e.first as? AppGroup)?.isFolder == true; guard !all.isEmpty, let w = window else { NSSound.beep(); return }
        let a = NSAlert(), one = list.count == 1, name = list[0].name
        let mine = all.allSatisfy(\.isMine), system = all.contains { $0.who.kind == .system || $0.who.kind == .service }
        a.messageText = one && dir ? "Stop everything at work in \(name)?" : one ? "Quit \(name)?" : "Quit these \(list.count) items?"
        var t: String
        if all.contains(where: endsSession) { t = "This ends your login session at once and closes every app. Unsaved work will be lost."; a.alertStyle = .critical }
        else if system { t = "It is part of macOS, which will usually start it again when it is needed." }
        else if one, let g = list[0] as? AppGroup, g.lead?.who.kind == .app { t = "\(name) will be asked to quit, and can offer to save your work first. Forcing it to quit loses unsaved changes." }
        else if one, dir { t = "\(all.count == 1 ? "One process that works" : "All \(Fmt.count(all.count)) processes that work") there will be asked to stop. Forcing stops at once, without a chance to tidy up." }
        else if one, all.count == 1 { t = "\(all[0].name) (process \(all[0].pid)) will be asked to stop. Forcing it stops it at once, without a chance to tidy up." }
        else { t = "\(Fmt.plural(all.count, "process", "processes")) will be asked to stop. Forcing them stops them at once, without a chance to tidy up." }
        let mute = one ? list[0].silentFor : nil; if let d = mute, mine { t = "\(name) has not responded for \(Fmt.duration(max(d, 1))). It will probably not hear a request to quit either. Forcing it stops it at once and loses whatever it has not saved." }
        if !mine { t += " It belongs to another user, so macOS will ask for an administrator's password." }
        // What macOS starts again at once is stopped for good only by turning its job off.
        let kept = one ? all.lazy.compactMap { Jobs.shared.keeper(of: $0.pid) }.first : nil; if let k = kept { t += "\n\nThe job “\(k.name)” starts it again as soon as it ends." + (canTurn(k) ? " To stop it for good, turn that job off." : "") }
        if !one { t += "\n\n" + list.prefix(8).map(\.name).joined(separator: ", ") + (list.count > 8 ? " and \(list.count - 8) more" : "") }
        a.informativeText = t
        // Whoever does not listen can only be forced, so then that comes first, as in macOS's own question.
        let deaf = mute != nil && mine; if deaf { a.messageText = "Force \(name) to quit?" }
        a.addButton(withTitle: deaf ? "Force Quit" : "Quit"); a.addButton(withTitle: deaf ? "Ask It to Quit" : "Force Quit"); a.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        a.buttons[deaf ? 0 : 1].hasDestructiveAction = true; if let k = kept, canTurn(k) { a.addButton(withTitle: "Turn Its Job Off…") }
        a.beginSheetModal(for: w) { r in
            if r == .alertFirstButtonReturn { stop(list, force: deaf) } else if r == .alertSecondButtonReturn { stop(list, force: !deaf) } else if r != .alertThirdButtonReturn, let k = kept, r.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1 { DispatchQueue.main.async { turn(k, from: w) } }
        }
    }
    static func stop(_ list: [Entity], force: Bool) {
        var direct: [Proc] = [], admin: [Proc] = []
        for e in list {
            let ps = procs([e]).filter { !untouchable($0) }
            if !force, let g = e as? AppGroup, !g.isFolder, let lead = g.lead, lead.who.kind == .app, lead.isMine, let app = NSRunningApplication(processIdentifier: lead.pid) { app.terminate(); continue }
            if !force, let p = e as? Proc, p.who.kind == .app, p.isMine, let app = NSRunningApplication(processIdentifier: p.pid), app.terminate() { continue }
            for p in ps { if p.isMine { direct.append(p) } else { admin.append(p) } }
        }
        for p in direct {
            // The number may have been reused since the list was drawn; make sure it is still the same process.
            guard Store.shared.procs[p.pid] === p else { continue }
            if p.isStopped && !force { kill(p.pid, SIGCONT) }
            if kill(p.pid, force ? SIGKILL : SIGTERM) != 0 && errno == EPERM { admin.append(p) }
        }
        admin = admin.filter { Store.shared.procs[$0.pid] === $0 }; if !admin.isEmpty { asAdministrator(admin.map(\.pid), force: force) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { AppControl.shared.sampler.now() }
    }
    /// Stops other users' processes through macOS's own password prompt.
    private static func asAdministrator(_ pids: [Int32], force: Bool) {
        DispatchQueue.global(qos: .userInitiated).async {
            let c = stopCommand(pids, force: force).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""); if c.isEmpty { return }
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.standardError = FileHandle.nullDevice
            p.arguments = ["-e", "do shell script \"\(c)\" with prompt \"Engine Room wants to stop a process that belongs to another user.\" with administrator privileges"]
            p.terminationHandler = { _ in DispatchQueue.main.async { AppControl.shared.sampler.now() } }; try? p.run()
        }
    }
    /// The prompt may wait a long time for its password, and by then a number can belong to somebody else. So each process
    /// is stopped only if it still has the start time it has now. Nothing but numbers and that date goes into the command.
    static func stopCommand(_ pids: [Int32], force: Bool) -> String {
        pids.compactMap { id in let b = born(id); return b.isEmpty ? nil : "if [ \"$(LC_ALL=C /bin/ps -o lstart= -p \(id))\" = \"\(b)\" ]; then /bin/kill -\(force ? "KILL" : "TERM") \(id); fi" }.joined(separator: "; ")
    }
    private static func born(_ id: Int32) -> String {
        let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/bin/ps"); p.arguments = ["-o", "lstart=", "-p", String(id)]; p.environment = ["LC_ALL": "C"]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }; let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).replacingOccurrences(of: "\n", with: ""); p.waitUntilExit()
        return s.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == ":") } ? s : ""
    }

    // MARK: Gentler things

    static func pause(_ e: [Entity], _ on: Bool) {
        for p in procs(e) where p.pid > 1 && p.isMine && p.pid != getpid() { kill(p.pid, on ? SIGSTOP : SIGCONT) }
        AppControl.shared.sampler.now()
    }
    static func isPaused(_ e: Entity) -> Bool { let p = procs([e]); return !p.isEmpty && p.allSatisfy(\.isStopped) }
    /// Keeps a process on the slower cores and lets others have the disk first. Fully reversible.
    static func slow(_ e: [Entity], _ on: Bool) {
        for p in procs(e) where p.isMine && p.pid > 1 && Store.shared.procs[p.pid] === p { _ = er_set_background(p.pid, on) }
        _ = e.map(isSlowed); AppControl.shared.shell?.inspector.reload(); AppControl.shared.shell?.tick()
    }
    static func isSlowed(_ e: Entity) -> Bool { let l = procs([e]).filter { $0.isMine && $0.pid > 1 }; for p in l { p.isSlowed = er_is_background(p.pid) == 1 }; return !l.isEmpty && l.allSatisfy(\.isSlowed) }
    static func reveal(_ e: Entity) {
        if let g = e as? AppGroup, g.isFolder { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: g.path)]); return }
        let p = (e as? AppGroup)?.lead ?? e as? Proc, path = p.map { $0.who.kind == .app && !$0.who.bundle.isEmpty ? $0.who.bundle : $0.who.path } ?? ""
        if !path.isEmpty { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    }
    static func copy(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
    static func describe(_ e: Entity) -> String {
        var l = ["\(e.name)\(e.detail.isEmpty ? "" : " (\(e.detail))")"]
        if let p = e as? Proc { l += ["Process \(p.pid), started by \(p.who.user)"]; if !p.who.path.isEmpty { l.append(p.who.path) }; if p.who.args.count > 1 { l.append(Namer.masked(p.who.args).joined(separator: " ")) } } else if let g = e as? AppGroup { l.append(Fmt.plural(g.procs.count, "process", "processes")) }
        l.append("CPU \(Entity.format(.cpu, e.steady.cpu)), memory \(Fmt.memory(e.memory)), GPU \(Fmt.percent(e.steady.gpu))%, energy \(Fmt.watts(e.steady.watts)), disk \(Fmt.rate(e.steady.disk)), network \(Fmt.rate(e.steady.net))")
        return l.joined(separator: "\n")
    }

    // MARK: Sampling

    /// Apple's own sampling tool: where a process spends its time, over two seconds.
    static func sample(_ p: Proc) {
        let w = TextWindow.open("Sampling \(p.name)", "Watching what \(p.name) does for two seconds…")
        DispatchQueue.global(qos: .userInitiated).async {
            let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/sample"); t.arguments = [String(p.pid), "2", "-mayDie", "-file", "/dev/stdout"]
            let out = Pipe(); t.standardOutput = out; t.standardError = out
            do { try t.run() } catch { DispatchQueue.main.async { w.text = "The sampling tool could not be started: \(error.localizedDescription)" }; return }
            let d = out.fileHandleForReading.readDataToEndOfFile(); t.waitUntilExit(); let s = String(decoding: d, as: UTF8.self)
            DispatchQueue.main.async { w.window?.title = "Sample of \(p.name)"; w.text = s.count < 60 ? "macOS did not allow \(p.name) to be sampled. That is normal for protected and system processes.\n\n" + s : s }
        }
    }

    // MARK: The menu

    static func menu(_ e: [Entity], shell: Shell) -> NSMenu? {
        guard let first = e.first else { return nil }; Jobs.shared.refresh()
        let m = NSMenu(), one = e.count == 1, all = procs(e), mine = all.contains { $0.isMine && $0.pid > 1 }; m.autoenablesItems = false
        if one { m.addItem(MenuItem("Inspect", key: "i") { shell.inspect(first) }) }
        if one, let g = first as? AppGroup, g.key.hasPrefix("app:"), let l = g.lead, let app = NSRunningApplication(processIdentifier: l.pid) { m.addItem(MenuItem("Bring \(g.name) to the Front") { app.activate() }) }
        m.addItem(.separator())
        let dir = (first as? AppGroup)?.isFolder == true; m.addItem(MenuItem(one && dir ? "Stop Everything in \(first.name)…" : one ? "Quit \(first.name)…" : "Quit \(e.count) Items…", key: "\u{8}", enabled: e.contains(where: canQuit)) { quit(e, from: shell.window) })
        if e.allSatisfy(isPaused) { m.addItem(MenuItem("Resume", enabled: mine) { pause(e, false) }) } else { m.addItem(MenuItem("Pause", enabled: mine) { pause(e, true) }) }
        let slowed = e.contains(where: isSlowed); m.addItem(MenuItem("Keep Off the Fast Cores", state: slowed, enabled: mine) { slow(e, !slowed) })
        m.addItem(.separator())
        if one { let on = Meters.shared.of(first) != nil; m.addItem(MenuItem("Measure What It Uses", state: on) { Meters.shared.toggle(first) }) }
        if one { let l = Lookout.shared; for (t, k) in [("Tell Me When It Ends", Watch.Kind.ends), ("Tell Me When It Goes Quiet", .quiet), ("Keep the Mac Awake Until It Ends", .awake)] { m.addItem(MenuItem(t, state: l.isWatching(first, k)) { l.watch(first, k) }) }; m.addItem(.separator()) }
        if one {
            m.addItem(MenuItem("Show in Finder", enabled: !((first as? Proc)?.who.path.isEmpty ?? false)) { reveal(first) })
            if let p = first as? Proc ?? (first as? AppGroup).flatMap({ $0.procs.count == 1 ? $0.procs[0] : nil }) {
                if !p.who.folder.isEmpty { m.addItem(MenuItem("Open Its Folder") { NSWorkspace.shared.open(URL(fileURLWithPath: p.who.folder)) }) }
                m.addItem(MenuItem("Sample for Two Seconds", enabled: p.isMine) { sample(p) })
                m.addItem(MenuItem("Copy Process ID \(p.pid)") { copy(String(p.pid)) })
            }
            // A script's name is its owner's business, and no search would know it.
            if !dir, ((first as? Proc) ?? (first as? AppGroup)?.lead)?.who.kind != .script { m.addItem(MenuItem("Look It Up Online") { var u = URLComponents(string: "https://duckduckgo.com/")!; u.queryItems = [URLQueryItem(name: "q", value: "macOS process \(first.name)")]; if let l = u.url { NSWorkspace.shared.open(l) } }) }
        }
        m.addItem(MenuItem("Copy Details") { copy(e.map(describe).joined(separator: "\n\n")) })
        return m
    }
}

/// A plain window of text, for samples and reports.
final class TextWindow: NSWindowController, NSWindowDelegate {
    private static var open: [TextWindow] = []
    private let view = NSTextView()
    var text: String { get { view.string } set { view.string = newValue } }
    static func open(_ title: String, _ s: String) -> TextWindow {
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 820, height: 620), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false); w.title = title; w.isReleasedWhenClosed = false
        let c = TextWindow(window: w); w.delegate = c; let s0 = NSScrollView(frame: w.contentView!.bounds); s0.autoresizingMask = [.width, .height]; s0.hasVerticalScroller = true; s0.hasHorizontalScroller = true
        c.view.isEditable = false; c.view.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular); c.view.textContainerInset = NSSize(width: 14, height: 14); c.view.isHorizontallyResizable = true; c.view.autoresizingMask = [.width]
        c.view.textContainer?.widthTracksTextView = false; c.view.textContainer?.containerSize = NSSize(width: 1e6, height: 1e6); c.view.maxSize = NSSize(width: 1e6, height: 1e6); c.view.frame = s0.bounds; c.view.usesFindBar = true
        s0.documentView = c.view; w.contentView?.addSubview(s0); c.text = s; w.center(); w.makeKeyAndOrderFront(nil); open.append(c); return c
    }
    func windowWillClose(_ n: Notification) { TextWindow.open.removeAll { $0 === self } }
}
