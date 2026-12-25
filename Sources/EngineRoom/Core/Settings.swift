//  Settings.swift
//  Everything the user can change, kept in the standard preferences file.

import AppKit

enum Settings {
    static var changed: [() -> Void] = []
    private static func tell() { changed.forEach { $0() } }
    /// When drawing test pictures nothing is written to the preferences file.
    static var scratch: [String: Any]?
    private static let defaults: [String: Any] = ["interval": 1.0, "background": 5.0, "appearance": 0, "wholeMac": false, "menuBar": 1, "menuFigures": [0], "dockDial": true, "companion": false, "keepRunning": true, "alertMemory": false, "alertCPU": false, "alertHeat": false, "alertDisk": false, "alertSilent": false,
                                                  "history": true, "historyDays": 30, "inspector": true, "processMode": 0, "offered": false, "page": 0, "chartSpan": 120.0]
    private static func get<T>(_ k: String) -> T { (scratch != nil ? scratch![k] : UserDefaults.standard.object(forKey: k)) as? T ?? defaults[k] as! T }
    private static func set(_ k: String, _ v: Any?, quiet: Bool = false) { if scratch != nil { scratch![k] = v } else { UserDefaults.standard.set(v, forKey: k) }; if !quiet { tell() } }

    static var interval: Double { get { max(0.5, get("interval")) } set { set("interval", newValue) } }
    static var background: Double { get { max(1, get("background")) } set { set("background", newValue) } }
    /// 0 follows the system, 1 light, 2 dark.
    static var appearance: Int { get { get("appearance") } set { set("appearance", newValue) } }
    /// Show processor use as a share of the whole Mac instead of 100% per core. Read for every row, so it is kept to hand.
    private static var share: Bool?
    static var wholeMac: Bool { get { if let s = share { return s }; let s: Bool = get("wholeMac"); share = s; return s } set { share = newValue; set("wholeMac", newValue) } }
    /// 0 off, 1 dial, 2 dial with figures.
    static var menuBar: Int { get { get("menuBar") } set { set("menuBar", newValue) } }
    static var menuFigures: [Figure] { get { (get("menuFigures") as [Int]).compactMap(Figure.init).sorted { $0.rawValue < $1.rawValue } } set { set("menuFigures", newValue.map(\.rawValue)) } }
    static var dockDial: Bool { get { get("dockDial") } set { set("dockDial", newValue) } }
    /// The small dial that stays on top of other windows.
    static var companion: Bool { get { get("companion") } set { set("companion", newValue) } }
    static var keepRunning: Bool { get { get("keepRunning") } set { set("keepRunning", newValue) } }
    static var alertMemory: Bool { get { get("alertMemory") } set { set("alertMemory", newValue) } }
    static var alertCPU: Bool { get { get("alertCPU") } set { set("alertCPU", newValue) } }
    static var alertHeat: Bool { get { get("alertHeat") } set { set("alertHeat", newValue) } }
    static var alertDisk: Bool { get { get("alertDisk") } set { set("alertDisk", newValue) } }
    static var alertSilent: Bool { get { get("alertSilent") } set { set("alertSilent", newValue) } }
    static var history: Bool { get { get("history") } set { set("history", newValue) } }
    static var historyDays: Int { get { max(1, get("historyDays")) } set { set("historyDays", newValue) } }
    static var inspector: Bool { get { get("inspector") } set { set("inspector", newValue, quiet: true) } }
    static var processMode: Int { get { get("processMode") } set { set("processMode", newValue, quiet: true) } }
    static var columns: [String]? { get { (scratch != nil ? scratch!["columns"] : UserDefaults.standard.object(forKey: "columns")) as? [String] } set { set("columns", newValue, quiet: true) } }
    /// Seconds shown by every chart.
    static var chartSpan: Double { get { get("chartSpan") } set { set("chartSpan", newValue, quiet: true) } }
    static var page: Int { get { get("page") } set { set("page", newValue, quiet: true) } }
    /// Whether the offer to copy the app to Applications has been turned down.
    static var offered: Bool { get { get("offered") } set { set("offered", newValue, quiet: true) } }

    /// Turns "percent of one core" into whatever scale the user reads in.
    static func cpuShare(_ v: Float) -> Float { wholeMac ? v / Float(max(ProcessInfo.processInfo.activeProcessorCount, 1)) : v }
}
