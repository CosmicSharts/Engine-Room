//  Format.swift
//  Numbers to words, without NumberFormatter on the hot path.

import Foundation

enum Fmt {
    /// Fixed decimals with a thousands separator.
    static func fix(_ v: Double, _ digits: Int) -> String {
        guard v.isFinite else { return "–" }
        let neg = v < 0; var p = 1; for _ in 0..<digits { p *= 10 }
        let n = Int((abs(v) * Double(p)).rounded()); var whole = n / p; let part = n % p
        var s = ""
        if whole >= 1000 { var chunks: [String] = []; while whole >= 1000 { let c = whole % 1000; chunks.append(c < 10 ? "00\(c)" : c < 100 ? "0\(c)" : "\(c)"); whole /= 1000 }; s = "\(whole)," + chunks.reversed().joined(separator: ",") }
        else { s = String(whole) }
        if digits > 0 { var f = String(part); while f.count < digits { f = "0" + f }; s += "." + f }
        return neg && n != 0 ? "-" + s : s
    }
    static func count(_ v: Int) -> String { fix(Double(v), 0) }

    /// A percentage for a column: one decimal until it would only add noise.
    static func percent(_ v: Float) -> String { v < 0.05 ? "0" : v < 99.95 ? fix(Double(v), 1) : fix(Double(v), 0) }
    /// A percentage for a headline.
    static func whole(_ v: Float) -> String { v > 0.05 && v < 1 ? "<1%" : fix(Double(v), 0) + "%" }

    // Memory counts in 1024s and storage in 1000s, as macOS does.
    static func memory(_ b: UInt64) -> String { let (v, u) = memoryParts(b); return v + " " + u }
    static func memoryParts(_ b: UInt64) -> (String, String) {
        let d = Double(b)
        if d < 1024 { return ("0", "KB") }
        if d < 1_048_576 { return (fix(d / 1024, 0), "KB") }
        if d < 1_073_741_824 { let m = d / 1_048_576; return m < 10 ? (fix(m, 1), "MB") : m < 999.5 ? (fix(m, 0), "MB") : (fix(d / 1_073_741_824, 2), "GB") }
        let g = d / 1_073_741_824; return g < 9.995 ? (fix(g, 2), "GB") : g < 999.5 ? (fix(g, 1), "GB") : (fix(g / 1024, 2), "TB")
    }
    static func storage(_ b: UInt64) -> String { if b == 0 { return "0" }; let (v, u) = storageParts(Double(b)); return v + " " + u }
    static func storageParts(_ d: Double) -> (String, String) {
        if d < 1000 { return (fix(d, 0), "bytes") }
        if d < 1e6 { return (fix(d / 1e3, 0), "KB") }
        if d < 1e9 { let m = d / 1e6; return (fix(m, m < 10 ? 1 : 0), "MB") }
        if d < 1e12 { let g = d / 1e9; return (fix(g, g < 10 ? 2 : g < 100 ? 1 : 0), "GB") }
        let t = d / 1e12; return (fix(t, t < 10 ? 2 : 1), "TB")
    }
    static func rate(_ v: Float) -> String { let (a, u) = rateParts(v); return u.isEmpty ? a : a + " " + u }
    static func rateParts(_ v: Float) -> (String, String) {
        let d = Double(v)
        if d < 50 { return ("0", "") }
        if d < 999_500 { return (fix(d / 1e3, d < 9950 ? 1 : 0), "KB/s") }
        if d < 999_500_000 { let m = d / 1e6; return (fix(m, m < 99.95 ? 1 : 0), "MB/s") }
        return (fix(d / 1e9, 2), "GB/s")
    }
    /// Joules, in the unit on an electricity bill or a thousandth of it.
    static func energy(_ j: Double) -> String { let (a, u) = energyParts(j); return a + " " + u }
    static func energyParts(_ j: Double) -> (String, String) {
        let w = max(j, 0) / 3600; if w >= 999.5 { return (fix(w / 1000, 2), "kWh") }; if w >= 0.0995 { return (fix(w, w < 9.95 ? 2 : w < 99.5 ? 1 : 0), "Wh") }; return (fix(w * 1000, w * 1000 < 9.95 ? 1 : 0), "mWh")
    }
    /// A length of time as one says it, down to tenths of a second for something short.
    static func span(_ s: Double) -> String { s < 9.95 ? fix(max(s, 0), 1) + " s" : duration(s) }
    static func watts(_ w: Float) -> String { let (a, u) = wattParts(w); return u.isEmpty ? a : a + " " + u }
    static func wattParts(_ w: Float) -> (String, String) {
        if !w.isFinite || w < 0 { return ("–", "") }
        if w < 0.005 { return ("0", "") }
        if w < 0.995 { return (fix(Double(w * 1000), 0), "mW") }
        return (fix(Double(w), w < 99.95 ? 1 : 0), "W")
    }
    static func clock(_ mhz: Float) -> String { mhz <= 0 ? "–" : fix(Double(mhz) / 1000, 2) + " GHz" }
    static func celsius(_ c: Float) -> String { c.isFinite && c > 0 ? fix(Double(c), 0) + " °C" : "–" }

    /// For the marks of a scale: "50.0 W" becomes "50 W" and "0.50 GHz" becomes "0.5 GHz".
    static func trim(_ s: String) -> String {
        guard let dot = s.firstIndex(of: ".") else { return s }
        var end = s.index(after: dot); while end < s.endIndex, s[end].isNumber { end = s.index(after: end) }
        var keep = end; while keep > dot, "0.".contains(s[s.index(before: keep)]) { keep = s.index(before: keep); if keep == dot { break } }
        return String(s[..<keep]) + s[end...]
    }
    static func duration(_ s: Double) -> String {
        if s < 1 { return "under 1 s" }
        if s < 60 { return "\(Int(s)) s" }
        if s < 3600 { return "\(Int(s / 60)) min" }
        if s < 86400 { let h = Int(s / 3600), m = Int(s / 60) % 60; return m == 0 || h > 9 ? "\(h) h" : "\(h) h \(m) min" }
        let d = Int(s / 86400), h = Int(s / 3600) % 24; return h == 0 || d > 9 ? "\(d) d" : "\(d) d \(h) h"
    }
    /// Processor time, the way ps shows it.
    static func cpuTime(_ ns: UInt64) -> String {
        let t = Double(ns) / 1e9
        if t < 60 { return fix(t, t < 10 ? 2 : 1) + " s" }
        let s = Int(t); func two(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }
        return s < 3600 ? "\(s / 60):\(two(s % 60))" : "\(fix(Double(s / 3600), 0)):\(two(s / 60 % 60)):\(two(s % 60))"
    }
    private static let hm: DateFormatter = { let f = DateFormatter(); f.dateStyle = .none; f.timeStyle = .medium; return f }()
    private static let dhm: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; f.doesRelativeDateFormatting = true; return f }()
    private static let short: DateFormatter = { let f = DateFormatter(); f.dateStyle = .none; f.timeStyle = .short; return f }()
    private static let weekday: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d MMM HH:mm"); return f }()
    /// "14:02" today, "Yesterday, 14:02" or "Mon 21 Dec, 14:02" before that.
    static func day(_ epoch: Double) -> String { let d = Date(timeIntervalSince1970: epoch), c = Calendar.current; return c.isDateInToday(d) ? shortTime(epoch) : c.isDateInYesterday(d) ? date(epoch) : weekday.string(from: d) }
    static func time(_ epoch: Double) -> String { hm.string(from: Date(timeIntervalSince1970: epoch)) }
    static func shortTime(_ epoch: Double) -> String { short.string(from: Date(timeIntervalSince1970: epoch)) }
    static func date(_ epoch: Double) -> String { dhm.string(from: Date(timeIntervalSince1970: epoch)) }
    /// "Yesterday, 23:54 to 00:18", or just the first time when the two are a minute apart.
    static func stretch(_ a: Double, _ b: Double) -> String {
        day.string(from: Date(timeIntervalSince1970: a)) + ", " + shortTime(a) + (b - a > 90 ? " to " + shortTime(b) : "")
    }
    private static let day: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none; f.doesRelativeDateFormatting = true; return f }()
    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String { count(n) + " " + (n == 1 ? one : many ?? one + "s") }
}
