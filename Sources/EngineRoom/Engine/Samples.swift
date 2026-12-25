//  Samples.swift
//  What the engine hands to the screen each time it looks at the Mac.

import EngineC
import Foundation

func string<T>(_ tuple: T) -> String { withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }

/// Everything a process is using right now. A vector, so adding up an app is one instruction.
struct Flow {
    var v = SIMD16<Float>()
    /// Percent of one core.
    var cpu: Float { get { v[0] } set { v[0] = newValue } }
    var sys: Float { get { v[1] } set { v[1] = newValue } }
    /// The part spent on the fastest core type, percent of one core.
    var fast: Float { get { v[2] } set { v[2] = newValue } }
    /// Percent of the whole GPU.
    var gpu: Float { get { v[3] } set { v[3] = newValue } }
    /// Processor and graphics together.
    var watts: Float { get { v[4] } set { v[4] = newValue } }
    var gpuWatts: Float { get { v[5] } set { v[5] = newValue } }
    var diskRead: Float { get { v[6] } set { v[6] = newValue } }
    var diskWrite: Float { get { v[7] } set { v[7] = newValue } }
    var netIn: Float { get { v[8] } set { v[8] = newValue } }
    var netOut: Float { get { v[9] } set { v[9] = newValue } }
    var wakeups: Float { get { v[10] } set { v[10] = newValue } }
    /// Billions a second.
    var instructions: Float { get { v[11] } set { v[11] = newValue } }
    var cycles: Float { get { v[12] } set { v[12] = newValue } }
    /// Traffic that never leaves this Mac.
    var localIn: Float { get { v[13] } set { v[13] = newValue } }
    var localOut: Float { get { v[14] } set { v[14] = newValue } }
    var disk: Float { v[6] + v[7] }
    var net: Float { v[8] + v[9] }
}

struct ProcSample {
    var raw: er_proc
    var flow: Flow
    var gpuNs: UInt64 = 0
    var netIn: UInt64 = 0, netOut: UInt64 = 0
    var sockets: Int32 = 0
}

struct Connection: Codable {
    var id: UInt64, pid: Int32
    var tcp: Bool, v6: Bool, local: Bool, listening: Bool
    var lport: Int, rport: Int
    var laddr: String, raddr: String, state: String, process: String
    var rx: UInt64, tx: UInt64
    var inRate: Float = 0, outRate: Float = 0
    var rtt: Float, resent: UInt64
    /// Someone else opened it, to a port this Mac is listening on.
    var incoming = false
    /// How many alike were folded into this one for display.
    var count = 1
}

struct DiskSample: Codable {
    var bsd: String, name: String, `internal`: Bool, image: Bool, size: UInt64
    var read: Float = 0, write: Float = 0, readOps: Float = 0, writeOps: Float = 0
    /// Average time one request took, milliseconds.
    var latency: Float = 0
}
struct LinkSample: Codable {
    var name: String, up: Bool, loopback: Bool
    var rx: UInt64, tx: UInt64
    var inRate: Float = 0, outRate: Float = 0, wideIn: Float = 0, wideOut: Float = 0
    /// Links that reach other machines. Tunnels and bridges carry the same traffic a second time.
    var outside: Bool { name.hasPrefix("en") || name.hasPrefix("pdp_ip") || name.hasPrefix("awdl") }
}
struct Volume: Codable {
    var mount: String, device: String, fs: String, total: UInt64, free: UInt64, local: Bool, readOnly: Bool
    var name: String { mount == "/" ? Volume.bootName : (mount as NSString).lastPathComponent }
    /// Leaves out the small ones macOS keeps for itself.
    var worthShowing: Bool { total > 1_000_000_000 && !mount.hasPrefix("/System/") && !mount.hasPrefix("/private/") && !mount.hasPrefix("/Library/Developer/") }
    /// Two shares of one disk on the same server: counting both would count the room twice.
    func shares(diskWith o: Volume) -> Bool { !local && !o.local && mount != o.mount && total == o.total && server == o.server && abs(Double(free) - Double(o.free)) < Double(total) / 1000 }
    private var server: String { let d = device.drop { $0 == "/" }; return String((d.split(separator: "/").first ?? "").split(separator: "@").last ?? "").lowercased() }
    static let bootName: String = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "Macintosh HD"
}

struct Heat {
    /// Hottest reading in each place, not a number when this Mac has no such sensor.
    var cpu = Float.nan, gpu = Float.nan, ssd = Float.nan, battery = Float.nan, air = Float.nan, wireless = Float.nan, charger = Float.nan
    var cpuMean = Float.nan, gpuMean = Float.nan
    var count = 0
}

struct HostSample: Codable {
    var time = 0.0                  // seconds, counts through sleep
    var epoch = 0.0
    var interval = 0.0
    var user: Float = 0, sys: Float = 0          // percent of the whole processor
    var cores: [Float] = []                      // 0...1
    var load = [0.0, 0.0, 0.0]
    var memory = er_memory()
    var swapIn: Float = 0, swapOut: Float = 0    // bytes a second
    var gpu = er_gpu(), gpuPresent = false
    var gpuMHz: Float = -1, gpuWatts: Float = -1, aneWatts: Float = -1
    /// False for the first moments, before the chip's own counters are open. What stands in for them then is not worth plotting.
    var gpuSure = false, powerSure = false, netSure = false
    var coreMHz: [Float] = [], coreAwake: [Float] = []
    var cpuWatts: Float = -1, memRead: Float = -1, memWrite: Float = -1
    var totalWatts: Float = .nan
    var disks: [DiskSample] = []
    var diskRead: Float = 0, diskWrite: Float = 0, diskReadOps: Float = 0, diskWriteOps: Float = 0
    var links: [LinkSample] = []
    var netIn: Float = 0, netOut: Float = 0
    /// The same over the longer stretch the processes' own traffic is measured in.
    var wideIn: Float = 0, wideOut: Float = 0
    var heat = Heat()
    var fans: [er_fan] = []
    var thermal = 0
    var battery = er_battery()
    var volumes: [Volume] = []
    var processes = 0, threads = 0
    var cpu: Float { user + sys }
}

struct Tick {
    var host: HostSample
    var procs: [ProcSample]
    var born: [Int32: Identity]
    var connections: [Connection]?
    /// Seconds of processor time the engine itself spent on this pass.
    var cost: Double
    /// Only the Mac as a whole was looked at; the processes are as they were.
    var light = false
}
