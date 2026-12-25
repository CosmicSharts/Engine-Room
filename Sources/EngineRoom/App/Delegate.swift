//  Delegate.swift
//  Starting up, the main window, the menus and the look.

import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private(set) var window: NSWindow!
    let shell = Shell()
    private var look: NSKeyValueObservation?, menuBar: MenuBar?, dock: DockDial?, companion: Companion?
    private(set) lazy var settings = SettingsWindow()

    func applicationDidFinishLaunching(_ n: Notification) {
        AppDelegate.applyAppearance(); P = NSApp.effectiveAppearance.isDark ? .night : .day
        NSApp.mainMenu = mainMenu()
        window = AppDelegate.makeWindow(shell); window.delegate = self; AppControl.shared.shell = shell
        look = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in DispatchQueue.main.async { self?.appearanceChanged() } }
        Settings.changed.append { [weak self] in AppDelegate.applyAppearance(); self?.menuBar?.sync(); self?.dock?.sync(); self?.companion?.sync() }
        Icons.shared.onLoad = { [weak self] in self?.shell.redrawTree(); self?.menuBar?.redraw() }
        shell.open(PageID(rawValue: Settings.page) ?? .overview)
        Archive.shared.open(); Silence.shared.start(); menuBar = MenuBar(self); dock = DockDial(); companion = Companion(self); Alerts.shared.start(); Lookout.shared.start(); Meters.shared.start()
        Alerts.shared.onOpen = { [weak self] p, name in self?.showWindow(); self?.shell.open(p); if !name.isEmpty, let g = Store.shared.groups.first(where: { $0.name == name }) { self?.shell.inspect(g) } }
        AppControl.shared.onTick = [{ Archive.shared.add(Store.shared) }, { [weak self] in self?.menuBar?.tick() }, { [weak self] in self?.dock?.tick() }, { [weak self] in self?.companion?.tick() }, { Alerts.shared.look() }]
        let quiet = CommandLine.arguments.contains("--background") || AppDelegate.openedAtLogin
        AppControl.shared.start(); if quiet && Settings.menuBar > 0 { return }
        showWindow(); DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in if let w = self?.window { Mover.offer(w) } }
    }
    /// Opened by macOS at login rather than by a person. Then the dial in the menu bar is enough, and no window comes up.
    static var openedAtLogin: Bool {
        guard let e = NSAppleEventManager.shared().currentAppleEvent, e.eventID == AEEventID(kAEOpenApplication) else { return false }
        return e.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
    static func applyAppearance() { let a: NSAppearance? = Settings.appearance == 1 ? NSAppearance(named: .aqua) : Settings.appearance == 2 ? NSAppearance(named: .darkAqua) : nil; if NSApp.appearance?.name != a?.name { NSApp.appearance = a } }
    private func appearanceChanged() {
        let p = NSApp.effectiveAppearance.isDark ? Palette.night : .day; if p === P { return }; P = p; Art.turn()
        window.backgroundColor = P.ground.ns; shell.restyleTree(); menuBar?.restyle(); companion?.restyle(); settings.restyle()
    }
    static func makeWindow(_ shell: Shell, size: CGSize = CGSize(width: 1280, height: 830)) -> NSWindow {
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden; w.isReleasedWhenClosed = false; w.minSize = CGSize(width: 1060, height: 640); w.backgroundColor = P.ground.ns; w.title = "Engine Room"; w.collectionBehavior = [.fullScreenPrimary]; w.tabbingMode = .disallowed
        w.contentView = shell; w.acceptsMouseMovedEvents = true; return w
    }
    func showWindow() {
        if !window.isVisible { if !window.setFrameUsingName("Main") { window.center() }; window.setFrameAutosaveName("Main") }
        AppControl.shared.wakePictures(); window.makeKeyAndOrderFront(nil); NSApp.activate(); seen()
    }
    private func seen() { AppControl.shared.windowVisible = window.isVisible && window.occlusionState.contains(.visible) }
    func windowDidChangeOcclusionState(_ n: Notification) { seen() }
    func windowWillClose(_ n: Notification) { AppControl.shared.windowVisible = false; AppControl.shared.restPictures(after: 1) }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { !(Settings.keepRunning && Settings.menuBar > 0) }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { showWindow(); return false }
    func applicationWillTerminate(_ n: Notification) { Meters.shared.close(); Archive.shared.flush(wait: true) }
    func applicationSupportsSecureRestorableState(_ a: NSApplication) -> Bool { true }

    // MARK: Menus

    func askForFile() {
        showWindow(); let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = true; p.message = "Choose a file, a folder or a disk to see which programs have it open."; p.prompt = "Look"
        p.beginSheetModal(for: window) { [weak self] r in if r == .OK, let u = p.url { self?.shell.whoUses(u.path) } }
    }
    private let processMenu = NSMenu(title: "Process")
    func menuNeedsUpdate(_ m: NSMenu) {
        guard m === processMenu else { return }; m.removeAllItems()
        if window.isKeyWindow, let p = shell.current, let l = Act.menu(p.chosen, shell: shell) { for i in l.items { l.removeItem(i); m.addItem(i) } } else { let i = NSMenuItem(title: "Choose a Process First", action: nil, keyEquivalent: ""); i.isEnabled = false; m.addItem(i) }
    }
    private func mainMenu() -> NSMenu {
        let bar = NSMenu()
        func sub(_ t: String, _ m: NSMenu? = nil, _ items: [NSMenuItem] = []) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""), n = m ?? NSMenu(title: t); items.forEach(n.addItem); i.submenu = n; bar.addItem(i) }
        func std(_ t: String, _ s: Selector, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem { let i = NSMenuItem(title: t, action: s, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i }
        sub("Engine Room", nil, [MenuItem("About Engine Room") { AppDelegate.about() }, .separator(), MenuItem("Settings…", key: ",") { [weak self] in self?.settings.show() }, .separator(),
            std("Hide Engine Room", #selector(NSApplication.hide(_:)), "h"), std("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), std("Show All", #selector(NSApplication.unhideAllApplications(_:))), .separator(), std("Quit Engine Room", #selector(NSApplication.terminate(_:)), "q")])
        let copy = MenuItem("Copy a Report", key: "c") { Act.copy(Report.text()) }; copy.keyEquivalentModifierMask = [.command, .shift]
        let whose = MenuItem("Who Is Using a File or Folder…", key: "o") { [weak self] in self?.askForFile() }
        sub("File", nil, [MenuItem("Export Process List…", key: "e") { [weak self] in Report.export(self?.window) }, copy, .separator(), MenuItem("Measure the Whole Mac", key: "") { [weak self] in Meters.shared.measure(nil); self?.showWindow(); self?.shell.open(.measure) }, whose, .separator(), std("Close", #selector(NSWindow.performClose(_:)), "w")])
        sub("Edit", nil, [std("Undo", Selector(("undo:")), "z"), std("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(), std("Cut", #selector(NSText.cut(_:)), "x"), std("Copy", #selector(NSText.copy(_:)), "c"), std("Paste", #selector(NSText.paste(_:)), "v"), std("Select All", #selector(NSText.selectAll(_:)), "a"), .separator(),
            MenuItem("Find", key: "f") { [weak self] in self?.showWindow(); self?.shell.current.find() }, MenuItem("Find Anything…", key: "k") { [weak self] in self?.showWindow(); self?.shell.askAnything() }])
        var view: [NSMenuItem] = PageID.allCases.map { p in MenuItem(p.title, key: p.key) { [weak self] in self?.showWindow(); self?.shell.open(p) } }
        let small = MenuItem("Keep a Small Dial in Sight", key: "d") { Settings.companion.toggle() }; small.keyEquivalentModifierMask = [.command, .option]; small.state = Settings.companion ? .on : .off; Settings.changed.append { [weak small] in small?.state = Settings.companion ? .on : .off }
        view += [.separator(), MenuItem("Pause or Resume Updates", key: "p") { AppControl.shared.togglePause() }, MenuItem("Update Now", key: "r") { AppControl.shared.sampler.now() }, MenuItem("Close the Inspector", key: "0") { [weak self] in self?.shell.inspect(nil) }, small, .separator(), std("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])]
        (view[view.count - 4] as? MenuItem)?.keyEquivalentModifierMask = [.command, .option]
        sub("View", nil, view); processMenu.delegate = self; sub("Process", processMenu)
        let w = NSMenu(title: "Window"); [std("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), std("Zoom", #selector(NSWindow.performZoom(_:))), .separator(), MenuItem("Engine Room", key: "0") { [weak self] in self?.showWindow() }].forEach(w.addItem); sub("Window", w); NSApp.windowsMenu = w
        (w.items.last as? MenuItem)?.keyEquivalentModifierMask = [.command, .shift]
        return bar
    }
    static func about() {
        let p = NSMutableParagraphStyle(); p.alignment = .center
        NSApp.orderFrontStandardAboutPanel(options: [.credits: NSAttributedString(string: "What your Mac is doing, and who asked it to.\nReads everything as an ordinary user. Nothing leaves this Mac.", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p])]); NSApp.activate()
    }
}

extension NSView {
    /// Marks everything for drawing again without touching colours, for when icons arrive.
    func redrawTree() { if !isHidden { needsDisplay = true; subviews.forEach { $0.redrawTree() } } }
}

/// Offers to copy the app to this Mac when it is run from a shared disk, where it starts slowly and stops working if the disk goes away.
enum Mover {
    static func offer(_ w: NSWindow) {
        let from = Bundle.main.bundleURL; guard !Settings.offered, from.pathExtension == "app", from.path.hasPrefix("/Volumes/"), w.attachedSheet == nil else { return }
        let to = URL(fileURLWithPath: "/Applications/Engine Room.app"), there = FileManager.default.fileExists(atPath: to.path)
        let a = NSAlert(); a.messageText = there ? "Update the copy in Applications?" : "Copy Engine Room to Applications?"
        a.informativeText = "It is running from \(from.pathComponents.dropFirst(2).first ?? "another disk"). A copy on this Mac opens faster and keeps working when that disk is away." + (there ? " The older copy goes to the Trash." : "")
        a.addButton(withTitle: there ? "Update and Reopen" : "Copy and Reopen"); a.addButton(withTitle: "Not Now"); a.showsSuppressionButton = true; a.suppressionButton?.title = "Do not ask again"
        a.beginSheetModal(for: w) { r in
            if a.suppressionButton?.state == .on { Settings.offered = true }; guard r == .alertFirstButtonReturn else { return }
            do {
                try install(from, to) { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }; let c = NSWorkspace.OpenConfiguration(); c.createsNewApplicationInstance = true
                NSWorkspace.shared.openApplication(at: to, configuration: c) { _, e in if e == nil { DispatchQueue.main.async { NSApp.terminate(nil) } } }
            } catch { let b = NSAlert(); b.messageText = "Engine Room could not be copied"; b.informativeText = error.localizedDescription + " You can drag it to Applications yourself."; b.beginSheetModal(for: w) }
        }
    }
    /// The new copy is complete before the older one is moved out of its way, so a disk that goes away halfway does no harm.
    static func install(_ from: URL, _ to: URL, retire: (URL) throws -> Void) throws {
        let fm = FileManager.default, half = to.deletingLastPathComponent().appendingPathComponent(".Engine Room \(getpid()).app"); defer { try? fm.removeItem(at: half) }
        if fm.fileExists(atPath: to.path), Bundle(url: to)?.bundleIdentifier != Bundle(url: from)?.bundleIdentifier { throw CocoaError(.fileWriteFileExists) }
        try? fm.removeItem(at: half); try fm.copyItem(at: from, to: half)
        // A shared disk gives every file marks of its own, which do not belong inside a signed app.
        for u in [half] + (fm.enumerator(at: half, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []) { for n in ["com.apple.FinderInfo", "com.apple.ResourceFork"] { removexattr(u.path, n, XATTR_NOFOLLOW) } }
        if fm.fileExists(atPath: to.path) { try retire(to) }; try fm.moveItem(at: half, to: to)
    }
}
