//  engine-check
//  Compares what the engine reads with what Apple's own tools say over the same few seconds.
//  usage: engine-check [cost|cpu|power|memory|disk|network|gpu|sensors|inspect|all]

import EngineC
import Foundation

func shell(_ path: String, _ args: [String]) -> String {
    let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "" }
    let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return String(decoding: d, as: UTF8.self)
}
func pad(_ s: String, _ n: Int) -> String { s.count >= n ? String(s.prefix(n)) : s + String(repeating: " ", count: n - s.count) }
func f(_ v: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f", v) }
func str<T>(_ tuple: T) -> String { withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
func cpuMs() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) * 1e3 + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e3 }

var buffer = [er_proc](repeating: er_proc(), count: 4096)
func processes() -> [Int32: er_proc] {
    let n = Int(er_processes(&buffer, 4096)); var d = [Int32: er_proc](minimumCapacity: n)
    for i in 0..<n { d[buffer[i].pid] = buffer[i] }
    return d
}
func ticks() -> (busy: Double, total: Double) {
    var t = [er_ticks](repeating: er_ticks(), count: 64); let n = Int(er_cpu_ticks(&t, 64)); var b = 0.0, a = 0.0
    for i in 0..<n { let x = t[i]; b += Double(x.user) + Double(x.sys) + Double(x.nice); a += Double(x.user) + Double(x.sys) + Double(x.nice) + Double(x.idle) }
    return (b, a)
}

func cost() {
    print("\n== What one pass costs (CPU time of this process, average of 20)")
    func time(_ name: String, _ body: () -> String) {
        _ = body(); var note = ""
        let c0 = cpuMs(), w0 = er_now_ns(); for _ in 0..<20 { note = body() }
        print("  \(pad(name, 22)) cpu \(f((cpuMs() - c0) / 20, 2)) ms   wall \(f(Double(er_now_ns() - w0) / 20e6, 2)) ms   \(note)")
    }
    time("processes") { "\(er_processes(&buffer, 4096)) processes" }
    time("cpu ticks") { var t = [er_ticks](repeating: er_ticks(), count: 64); return "\(er_cpu_ticks(&t, 64)) cores" }
    time("memory") { var m = er_memory(); er_read_memory(&m); return "" }
    for (n, m) in [("gpu clock and power", ER_HW_GPU), ("core clocks", ER_HW_CLOCKS), ("cpu power, traffic", ER_HW_POWER)] { time(n) { var h = er_hw(); return "\(er_hw_sample(Int32(m), &h))" } }
    time("gpu status") { var g = er_gpu(); return "\(er_gpu_status(&g))" }
    time("gpu per process") { var c = [er_gpu_client](repeating: er_gpu_client(), count: 512); return "\(er_gpu_clients(&c, 512)) processes" }
    let w = er_now_ns(); let n = er_smc_open(); print("  sensors found once: \(n) temperatures in \(f(Double(er_now_ns() - w) / 1e6)) ms")
    time("temperatures") { var s = [er_sensor](repeating: er_sensor(), count: 400); return "\(er_temperatures(&s, 400)) sensors" }
    time("fans") { var s = [er_fan](repeating: er_fan(), count: 8); return "\(er_fans(&s, 8)) fans" }
    time("disks") { var s = [er_disk](repeating: er_disk(), count: 32); return "\(er_disks(&s, 32)) disks" }
    time("volumes") { var s = [er_volume](repeating: er_volume(), count: 64); return "\(er_volumes(&s, 64)) volumes" }
    time("interfaces") { var s = [er_interface](repeating: er_interface(), count: 64); return "\(er_interfaces(&s, 64)) interfaces" }
    _ = er_net_start(); usleep(300_000)
    time("connections") { er_net_refresh(); var s = [er_connection](repeating: er_connection(), count: 4096); return "\(er_net_connections(&s, 4096)) sockets" }
    time("battery") { var b = er_battery(); return "\(er_read_battery(&b))" }
}

func cpu() {
    print("\n== Processor, 6 seconds, against top and ps")
    _ = processes(); usleep(1_200_000)                       // lets the shared coalitions settle
    let a = processes(), t0 = ticks(), w0 = er_now_ns()
    let top = shell("/usr/bin/top", ["-l", "2", "-s", "6", "-F", "-R", "-n", "2000", "-stats", "pid,cpu,mem,command"])
    let b = processes(), t1 = ticks(), secs = Double(er_now_ns() - w0) / 1e9
    var topCPU: [Int32: (Double, String)] = [:]; var seen = 0
    for line in top.split(separator: "\n") {
        if line.hasPrefix("PID") { seen += 1; continue }
        guard seen == 2 else { continue }
        let p = line.split(separator: " ", omittingEmptySubsequences: true); guard p.count >= 4, let pid = Int32(p[0]), let c = Double(p[1]) else { continue }
        topCPU[pid] = (c, String(p[2]))
    }
    var rows: [(Int32, String, Double, UInt32, Double)] = []; var total = 0.0, coalitionTotal = 0.0
    for (pid, y) in b { guard let x = a[pid], x.start_us == y.start_us, y.cpu_ns >= x.cpu_ns else { continue }
        let c = Double(y.cpu_ns - x.cpu_ns) / 1e9 / secs * 100; total += c; if y.flags & UInt32(ER_COALITION) != 0 { coalitionTotal += c }
        rows.append((pid, str(y.comm), c, y.flags, Double(y.footprint) / 1048576)) }
    rows.sort { $0.2 > $1.2 }
    let busy = (t1.busy - t0.busy) / (t1.total - t0.total) * 100 * Double(ProcessInfo.processInfo.processorCount)
    print("  all processes \(f(total))%   host busy \(f(busy))%   (system processes \(f(coalitionTotal))%)")
    print("  \(pad("process", 24)) \(pad("engine", 9)) \(pad("top", 9)) \(pad("engine MB", 11)) \(pad("top mem", 9)) source")
    for r in rows.prefix(16) + rows.filter({ $0.0 < 2 }) { let t = topCPU[r.0]
        print("  \(pad(r.1 + " " + String(r.0), 24)) \(pad(f(r.2), 9)) \(pad(t.map { f($0.0) } ?? "-", 9)) \(pad(f(r.4), 11)) \(pad(t?.1 ?? "-", 9)) \(r.3 & UInt32(ER_SHARED) != 0 ? "coalition, shared" : r.3 & UInt32(ER_COALITION) != 0 ? "coalition" : "exact")") }
    let unread = b.values.filter { $0.flags & UInt32(ER_READABLE | ER_COALITION | ER_ZOMBIE) == 0 }
    print("  \(b.count) processes, \(b.values.filter { $0.flags & UInt32(ER_READABLE) != 0 }.count) exact, \(b.values.filter { $0.flags & UInt32(ER_COALITION) != 0 }.count) by coalition, \(b.values.filter { $0.flags & UInt32(ER_ZOMBIE) != 0 }.count) zombies, \(unread.count) unreadable")
}

func steady() {
    print("\n== Steadiness, 60 passes over 18 seconds: nothing may exceed what the Mac can do")
    var a = processes(), w0 = er_now_ns(), bad = 0, moved = 0, worst = 0.0, sums: [Double] = []
    for _ in 0..<60 { usleep(300_000); let b = processes(), w1 = er_now_ns(), secs = Double(w1 - w0) / 1e9; var total = 0.0
        for (pid, y) in b { guard let x = a[pid], x.start_us == y.start_us else { continue }
            if (x.flags ^ y.flags) & UInt32(ER_READABLE | ER_COALITION) != 0 { moved += 1; continue }                 // the app takes a new starting point here too
            let c = Double(Int64(bitPattern: y.cpu_ns &- x.cpu_ns)) / 1e9 / secs, w = Double(Int64(bitPattern: y.energy_nj &- x.energy_nj)) / 1e9 / secs
            let d = Double(Int64(bitPattern: y.disk_read &- x.disk_read)) / 1e9 / secs
            if c < -0.001 || c > 18.5 || w < -0.001 || w > 90 || d < -0.001 || d > 12 { bad += 1; print("  ! pid \(pid) \(str(y.comm)) cpu \(f(c, 2)) cores, \(f(w)) W, \(f(d)) GB/s flags \(x.flags)->\(y.flags)") }
            worst = max(worst, c); total += c }
        sums.append(total); a = b; w0 = w1 }
    print("  \(bad) impossible readings; busiest process \(f(worst, 2)) cores; all processes \(f(sums.min()!, 1)) to \(f(sums.max()!, 1)) cores; \(moved) changed how they are read")
}

func power() {
    print("\n== Power, 4 seconds")
    _ = er_smc_open(); var h = er_hw(); let every = Int32(ER_HW_ALL); _ = er_hw_sample(every, &h); _ = processes(); usleep(1_000_000)
    _ = er_hw_sample(every, &h); let a = processes(), w0 = er_now_ns(); var sys = 0.0, n = 0.0
    for _ in 0..<8 { usleep(500_000); sys += Double(er_smc_float("PSTR")); n += 1 }
    _ = er_hw_sample(every, &h); let b = processes(), secs = Double(er_now_ns() - w0) / 1e9
    var own = 0.0, system = 0.0
    for (pid, y) in b { guard let x = a[pid], x.start_us == y.start_us, y.energy_nj >= x.energy_nj else { continue }
        let w = Double(y.energy_nj - x.energy_nj) / 1e9 / secs; if y.flags & UInt32(ER_COALITION) != 0 { system += w } else { own += w } }
    print("  whole Mac \(f(sys / n)) W   cpu (hardware) \(f(Double(h.cpu_watts))) W   cpu (sum of processes) \(f(own + system)) W = yours \(f(own)) + system \(f(system))   gpu \(f(Double(h.gpu_watts))) W   ane \(f(Double(h.ane_watts))) dram \(f(Double(h.dram_watts)))")
    print("  memory traffic: read \(f(Double(h.mem_read_gbs))) GB/s, write \(f(Double(h.mem_write_gbs))) GB/s   gpu \(f(Double(h.gpu_mhz), 0)) MHz active \(f(Double(h.gpu_active) * 100))%")
    let mhz = withUnsafeBytes(of: h.core_mhz) { Array($0.bindMemory(to: Float.self)) }, act = withUnsafeBytes(of: h.core_active) { Array($0.bindMemory(to: Float.self)) }
    print("  cores: " + (0..<Int(h.core_count)).map { "\(f(Double(mhz[$0]) / 1000, 2))@\(f(Double(act[$0]) * 100, 0))%" }.joined(separator: " "))
    var topo = [er_core](repeating: er_core(), count: 64); let k = Int(er_topology(&topo, 64)); var last: Int32 = -1
    for i in 0..<k where topo[i].cluster != last { last = topo[i].cluster; var m = [UInt32](repeating: 0, count: 64); let q = Int(er_cluster_clocks(last, topo[i].type, &m, 64)); print("  cluster \(last) type \(UnicodeScalar(UInt8(topo[i].type))): \(m.prefix(q).map(String.init).joined(separator: " ")) MHz") }
}

func memory() {
    print("\n== Memory, against vm_stat, swapusage and top")
    var m = er_memory(); er_read_memory(&m); let g = { (v: UInt64) in f(Double(v) / 1073741824, 2) }
    print("  app \(g(m.app))  wired \(g(m.wired))  compressed \(g(m.compressed)) (holding \(g(m.compressor_holds)))  cached \(g(m.cached))  free \(g(m.free))  total \(g(m.total)) GB   pressure \(m.pressure) available \(m.available_percent)%")
    print("  swap \(g(m.swap_used)) of \(g(m.swap_total)) GB   swapped in \(g(m.swapins)) out \(g(m.swapouts)) GB")
    print("  " + shell("/usr/sbin/sysctl", ["vm.swapusage"]).trimmingCharacters(in: .newlines))
    for l in shell("/usr/bin/vm_stat", []).split(separator: "\n") where l.contains("wired") || l.contains("Anonymous") || l.contains("File-backed") || l.contains("occupied") || l.contains("purgeable") || l.contains("stored in") {
        let p = l.split(separator: ":"); let v = Double(p[1].trimmingCharacters(in: CharacterSet(charactersIn: " ."))) ?? 0; print("  vm_stat \(pad(String(p[0]), 34)) \(f(v * 16384 / 1073741824, 2)) GB") }
}

func disk() {
    print("\n== Disk, 5 seconds, against iostat")
    func read() -> [er_disk] { var s = [er_disk](repeating: er_disk(), count: 32); let n = Int(er_disks(&s, 32)); return Array(s.prefix(n)) }
    let a = read(), w0 = er_now_ns(); let io = shell("/usr/sbin/iostat", ["-d", "-K", "-c", "2", "-w", "5"]); let b = read(), secs = Double(er_now_ns() - w0) / 1e9
    for y in b { guard let x = a.first(where: { str($0.bsd) == str(y.bsd) }) else { continue }
        print("  \(pad(str(y.bsd), 8)) \(pad(str(y.name), 26)) read \(f(Double(y.read_bytes - x.read_bytes) / secs / 1e6)) MB/s  write \(f(Double(y.write_bytes - x.write_bytes) / secs / 1e6)) MB/s  together \(f(Double(y.read_bytes - x.read_bytes + y.write_bytes - x.write_bytes) / secs / 1048576)) MiB/s  \(y.internal ? "internal" : "external") \(f(Double(y.size) / 1e9)) GB") }
    print(io.split(separator: "\n").map { "  iostat " + $0 }.joined(separator: "\n"))
    var h = er_ssd_health(); print("  SSD health \(er_ssd(&h)): used \(h.percent_used)% spare \(h.spare)% \(h.celsius) C written \(f(Double(h.bytes_written) / 1e12, 2)) TB read \(f(Double(h.bytes_read) / 1e12, 2)) TB hours \(h.power_hours) cycles \(h.power_cycles) unsafe \(h.unsafe_shutdowns) errors \(h.media_errors)")
    var v = [er_volume](repeating: er_volume(), count: 64); let n = Int(er_volumes(&v, 64))
    for x in v.prefix(n) where !x.hidden { print("  volume \(pad(str(x.mount), 28)) \(pad(str(x.fs), 8)) free \(f(Double(x.free) / 1e9)) of \(f(Double(x.total) / 1e9)) GB \(x.local ? "" : "network")") }
}

func network() {
    print("\n== Network, 5 seconds, against netstat and nettop")
    print("  started \(er_net_start())"); usleep(300_000); er_net_refresh()
    func ifs() -> [er_interface] { var s = [er_interface](repeating: er_interface(), count: 64); let n = Int(er_interfaces(&s, 64)); return Array(s.prefix(n)) }
    func procs() -> [Int32: er_net_proc] { var s = [er_net_proc](repeating: er_net_proc(), count: 2048); let n = Int(er_net_processes(&s, 2048)); return Dictionary(s.prefix(n).map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }) }
    let a = ifs(), p0 = procs(), w0 = er_now_ns()
    let nt = shell("/usr/bin/nettop", ["-P", "-x", "-L", "2", "-d", "-s", "4", "-J", "bytes_in,bytes_out"])
    er_net_refresh(); let b = ifs(), p1 = procs(), secs = Double(er_now_ns() - w0) / 1e9
    for y in b where y.up { guard let x = a.first(where: { str($0.name) == str(y.name) }), y.rx + y.tx > x.rx + x.tx else { continue }
        print("  \(pad(str(y.name), 8)) in \(f(Double(y.rx - x.rx) / secs / 1e3)) kB/s  out \(f(Double(y.tx - x.tx) / secs / 1e3)) kB/s\(y.loopback ? "  (loopback)" : "")") }
    var rows: [(Int32, Double, Double, Double)] = []
    for (pid, y) in p1 { let x = p0[pid] ?? er_net_proc(); rows.append((pid, Double(y.rx &- x.rx) / secs / 1e3, Double(y.tx &- x.tx) / secs / 1e3, Double(y.local_rx &- x.local_rx) / secs / 1e3)) }
    rows.sort { $0.1 + $0.2 > $1.1 + $1.2 }
    let claimedIn = rows.reduce(0) { $0 + $1.1 }, claimedOut = rows.reduce(0) { $0 + $1.2 }; var wireIn = 0.0, wireOut = 0.0
    for y in b where !y.loopback && str(y.name).hasPrefix("en") { guard let x = a.first(where: { str($0.name) == str(y.name) }) else { continue }
        wireIn += Double(y.rx - x.rx) - 66 * Double(y.rx_packets - x.rx_packets); wireOut += Double(y.tx - x.tx) - 66 * Double(y.tx_packets - x.tx_packets) }
    print("  claimed by processes: in \(f(claimedIn)) out \(f(claimedOut)) kB/s; left for the kernel (file sharing): in \(f(wireIn / secs / 1e3 - claimedIn)) out \(f(wireOut / secs / 1e3 - claimedOut)) kB/s")
    for r in rows.prefix(8) { print("    pid \(pad(String(r.0), 7)) in \(pad(f(r.1), 10)) out \(pad(f(r.2), 10)) kB/s   local in \(f(r.3))") }
    let blocks = nt.components(separatedBy: ",bytes_in,bytes_out,"); if let last = blocks.last {
        var top: [(String, Double, Double)] = last.split(separator: "\n").compactMap { let q = $0.split(separator: ","); guard q.count >= 3, let i = Double(q[1]), let o = Double(q[2]) else { return nil }; return (String(q[0]), i / 4e3, o / 4e3) }
        top.sort { $0.1 + $0.2 > $1.1 + $1.2 }; for r in top.prefix(8) { print("    nettop \(pad(r.0, 28)) in \(pad(f(r.1), 10)) out \(f(r.2)) kB/s") } }
    var c = [er_connection](repeating: er_connection(), count: 4096); let n = Int(er_net_connections(&c, 4096)); var states: [String: Int] = [:]
    for x in c.prefix(n) { states[(x.proto == 6 ? "TCP " : "UDP ") + str(x.state), default: 0] += 1 }
    print("  sockets \(n): \(states.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
    let lis = Set(c.prefix(n).filter { $0.listening }.map { "\($0.lport)/\($0.pid)" }), ns = Set(shell("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN"]).split(separator: "\n").dropFirst().compactMap { l -> String? in let q = l.split(separator: " ", omittingEmptySubsequences: true); guard q.count > 8, let port = q[8].split(separator: ":").last else { return nil }; return "\(port)/\(q[1])" })
    print("  listening: engine \(lis.count), lsof \(ns.count) (yours only); in lsof but not engine: \(ns.subtracting(lis).sorted())")
    for x in c.prefix(n).filter({ $0.rx > 0 && !$0.local_only && $0.proto == 6 }).prefix(4) { print("    \(pad(str(x.process), 22)) \(str(x.laddr)):\(x.lport) to \(str(x.raddr)):\(x.rport) \(str(x.state)) rtt \(x.rtt_ms) retx \(x.retransmitted)") }
}

func gpu() {
    print("\n== Graphics, 3 seconds")
    func read() -> [Int32: UInt64] { var c = [er_gpu_client](repeating: er_gpu_client(), count: 512); let n = Int(er_gpu_clients(&c, 512)); return Dictionary(c.prefix(n).map { ($0.pid, $0.gpu_ns) }, uniquingKeysWith: +) }
    var g = er_gpu(); _ = er_gpu_status(&g); let a = read(), w0 = er_now_ns(); var u = 0.0; for _ in 0..<6 { usleep(500_000); _ = er_gpu_status(&g); u += Double(g.utilization) / 6 }
    let b = read(), secs = Double(er_now_ns() - w0) / 1e9
    print("  \(str(g.model)), \(g.cores) cores, average load \(f(u))%, in use \(f(Double(g.in_use) / 1e9)) GB")
    let rows = b.map { ($0.key, Double($0.value &- (a[$0.key] ?? $0.value)) / 1e9 / secs * 100) }.sorted { $0.1 > $1.1 }
    print("  by process, sum \(f(rows.reduce(0) { $0 + $1.1 }))%: " + rows.prefix(6).map { "\($0.0)=\(f($0.1))%" }.joined(separator: "  "))
    var mhz = [UInt32](repeating: 0, count: 64); let n = Int(er_gpu_clocks(&mhz, 64)); print("  clocks \(mhz.prefix(n).map(String.init).joined(separator: " ")) MHz")
}

func sensors() {
    print("\n== Sensors"); print("  \(er_smc_open()) temperature keys, thermal pressure \(er_thermal_pressure())")
    var s = [er_sensor](repeating: er_sensor(), count: 400); let n = Int(er_temperatures(&s, 400)); var g: [String: [Float]] = [:]
    for x in s.prefix(n) { g[String(str(x.key).prefix(2)), default: []].append(x.value) }
    print("  " + g.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value.count) \(f(Double($0.value.min()!), 0))-\(f(Double($0.value.max()!), 0))" }.joined(separator: "  "))
    var fans = [er_fan](repeating: er_fan(), count: 8); let nf = Int(er_fans(&fans, 8)); for x in fans.prefix(nf) { print("  fan \(f(Double(x.rpm), 0)) rpm (\(f(Double(x.min), 0)) to \(f(Double(x.max), 0)), target \(f(Double(x.target), 0)))") }
    var b = er_battery(); if er_read_battery(&b) { print("  battery \(b.percent)% cycles \(b.cycles) \(b.max_mah)/\(b.design_mah) mAh \(f(Double(b.watts))) W \(f(Double(b.celsius))) C plugged \(b.plugged) charging \(b.charging) left \(b.minutes_left) adapter \(b.adapter_watts) W \(str(b.adapter)) in \(f(Double(b.system_watts_in))) W") }
}

func inspect() {
    print("\n== One process in depth (this shell's parent chain and the busiest of yours)")
    let a = processes(); guard let p = a.values.filter({ $0.flags & UInt32(ER_READABLE) != 0 }).max(by: { $0.cpu_ns < $1.cpu_ns }) else { return }
    var path = [CChar](repeating: 0, count: 4096); er_proc_path(p.pid, &path, 4096); var cwd = [CChar](repeating: 0, count: 4096); er_proc_cwd(p.pid, &cwd, 4096)
    print("  \(p.pid) \(String(cString: path))\n  cwd \(String(cString: cwd))  responsible \(er_responsible(p.pid))")
    var t = [er_thread](repeating: er_thread(), count: 4096); let n = Int(er_proc_threads(p.pid, &t, 4096)); let sum = t.prefix(n).reduce(0.0) { $0 + Double($1.user_ns + $1.sys_ns) }
    print("  \(n) threads (engine says \(p.threads)); live threads \(f(sum / 1e9)) s of the process total \(f(Double(p.cpu_ns) / 1e9)) s")
    for x in t.prefix(n).sorted(by: { $0.user_ns > $1.user_ns }).prefix(4) { print("    thread \(x.id) \(pad(str(x.name), 30)) \(f(Double(x.user_ns + x.sys_ns) / 1e9)) s usage \(x.cpu_usage) state \(x.state) pri \(x.priority)") }
    var fd = [er_fd](repeating: er_fd(), count: 1024); let k = Int(er_proc_fds(p.pid, &fd, 1024)); print("  \(k) open files; lsof says \(shell("/usr/sbin/lsof", ["-nP", "-a", "-p", String(p.pid), "-d", "0-9999"]).split(separator: "\n").count - 1)")
    for x in fd.prefix(k).prefix(5) { print("    fd \(x.fd) type \(x.type) \(str(x.name))") }
}

let all: [(String, () -> Void)] = [("cost", cost), ("cpu", cpu), ("steady", steady), ("power", power), ("memory", memory), ("disk", disk), ("network", network), ("gpu", gpu), ("sensors", sensors), ("inspect", inspect)]
let want = Set(CommandLine.arguments.dropFirst().isEmpty ? ["all"] : Array(CommandLine.arguments.dropFirst()))
for (name, run) in all where want.contains("all") || want.contains(name) { run() }
