//  AppControl.swift
//  Decides how often to look at the Mac and what to read, from what is on screen right now.

import AppKit

final class AppControl {
    static let shared = AppControl()
    let sampler = Sampler()
    weak var shell: Shell?
    private(set) var paused = false
    /// True while the window can be seen. Nothing is drawn when it cannot.
    var windowVisible = false { didSet { if windowVisible != oldValue { retune(); Lookout.shared.seen(windowVisible); if windowVisible { wakePictures(); shell?.tick() } else { restPictures(after: 30) } } } }
    var popoverOpen = false { didSet { retune() } }
    /// True while the small dial on top of other windows can be seen.
    var companionVisible = false { didSet { if companionVisible != oldValue { retune() } } }
    var onTick: [() -> Void] = []

    func start() {
        sampler.onTick = { [weak self] t in self?.received(t) }
        Settings.changed.append { [weak self] in self?.retune(); self?.shell?.syncSpeed() }
        retune(); sampler.start()
    }
    // MARK: Pictures

    /// A window nobody can see gives the memory of its pictures back, after a while so that flicking between apps costs nothing.
    private var resting = false, turn = 0
    func restPictures(after s: Double) {
        turn += 1; let n = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in guard let c = self, c.turn == n, !c.windowVisible, !c.resting else { return }; c.resting = true; c.shell?.dropPictures(); if !c.popoverOpen && !c.companionVisible { Art.rest() } }
    }
    func wakePictures() { turn += 1; if resting { resting = false; shell?.redrawTree() } }

    /// Listens in on every look, for keeping a tape.
    var onTape: ((Tick) -> Void)?
    func received(_ t: Tick) {
        onTape?(t)
        Stopwatch.cost("adding up") { Store.shared.apply(t) }; Stopwatch.cost("measuring") { Meters.shared.look(t) }; Stopwatch.cost("lookout") { Lookout.shared.look(light: t.light) }; if !t.light { Stopwatch.cost("insights") { Insights.shared.look() } }
        Stopwatch.cost("menu bar and Dock") { onTick.forEach { $0() } }
        if windowVisible { Stopwatch.cost("page") { shell?.tick() } }
    }
    func togglePause() { paused.toggle(); sampler.set(paused: paused); shell?.syncSpeed(); if !paused { sampler.now() } }

    func retune() {
        let warm: Sampler.Needs = Settings.menuBar == 2 && Settings.menuFigures.contains(.heat) ? [.heat] : []
        if windowVisible || popoverOpen {
            var n: Sampler.Needs = [.gpuByProcess, .network, .power]              // power is cheap, and its chart is on record whatever page is open
            if windowVisible, let s = shell, let p = s.current { n.formUnion(p.needs); if s.inspected != nil || s.asking != nil { n.insert(.sockets) } }
            sampler.set(pace: Settings.interval, needs: n.union(warm))
        } else {
            let counts = Meters.shared.running.contains { $0.bill.kind != .mac }, resting = !companionVisible && Lookout.shared.watches.isEmpty && !counts, shown = Settings.menuBar == 2 && (Settings.menuFigures.contains(.heat) || Settings.menuFigures.contains(.power))
            sampler.set(pace: companionVisible || counts ? Settings.interval : max(Settings.background, Settings.interval), needs: warm.union(counts ? [.gpuByProcess, .power, .network] : [.gpuByProcess, .power]), resting: resting, slowly: resting && !shown)
        }
    }
}
