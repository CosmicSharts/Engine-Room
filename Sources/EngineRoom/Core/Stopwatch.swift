//  Stopwatch.swift
//  Times the first moments of the app, for --bench. Costs nothing otherwise.

import Foundation
import EngineC

enum Stopwatch {
    static var on = false
    private static let lock = NSLock()
    private static var seen = Set<String>()
    /// Processor time spent under each name since the last time somebody asked, in milliseconds.
    private static var spent: [String: Double] = [:]
    static func cost<T>(_ name: String, _ work: () -> T) -> T {
        guard on else { return work() }; let a = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID), r = work(), ms = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - a) / 1e6
        lock.lock(); spent[name, default: 0] += ms; lock.unlock(); return r
    }
    static func bill() -> [(String, Double)] { lock.lock(); defer { spent = [:]; lock.unlock() }; return spent.sorted { $0.value > $1.value } }
    /// Milliseconds since macOS started this process, the first time each name comes by.
    static func mark(_ name: String) {
        guard on else { return }; lock.lock(); defer { lock.unlock() }
        guard seen.insert(name).inserted else { return }
        var k = kinfo_proc(), n = MemoryLayout<kinfo_proc>.stride, mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]; sysctl(&mib, 4, &k, &n, nil, 0)
        let s = k.kp_proc.p_un.__p_starttime, t = Date().timeIntervalSince1970 - Double(s.tv_sec) - Double(s.tv_usec) / 1e6
        print("  \(Int(t * 1000)) ms  \(name)")
    }
}
