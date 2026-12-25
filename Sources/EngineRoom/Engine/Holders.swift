//  Holders.swift
//  Who has something open in a place: the disk that will not eject, the folder that will not go, the file that is "in use".

import Foundation
import EngineC

final class Holders {
    static let shared = Holders()
    struct Hold {
        let path: String, files: Int, how: UInt32
        /// What the process does there, to follow its name.
        var text: String {
            let n = (path as NSString).lastPathComponent, more = files > 1 ? " and \(Fmt.count(files - 1)) more" : ""
            return how & 2 != 0 ? "writes to \(n)\(more)" : how & 1 != 0 ? "has \(n)\(more) open" : how & 4 != 0 ? "works in \(n)" : "runs from there"
        }
    }
    private(set) var place = "", holds: [Int32: Hold] = [:], known = false
    private var asked = 0.0, busy = false
    private let queue = DispatchQueue(label: "engine.holders", qos: .userInitiated)
    var onChange: (() -> Void)?

    /// A path as somebody would type it, made into the one the kernel uses; empty when it is not a path.
    static func place(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces); guard t.hasPrefix("/") || t.hasPrefix("~"), t.count > 1 else { return "" }
        let p = (t as NSString).expandingTildeInPath; if let r = realpath(p, nil) { defer { free(r) }; return String(cString: r) }; return (p as NSString).standardizingPath
    }
    /// Looks again every few seconds for as long as it is asked about.
    func ask(_ p: String) {
        if p != place { place = p; holds = [:]; known = false; asked = 0 }
        let t = Double(er_continuous_ns()) / 1e9; guard !p.isEmpty, !busy, t - asked > 3 else { return }; asked = t; busy = true
        queue.async { [weak self] in
            let cap = 4096, b = UnsafeMutablePointer<er_user>.allocate(capacity: cap); defer { b.deallocate() }; let n = Int(er_users(p, b, Int32(cap))), me = getpid(); var out: [Int32: Hold] = [:]
            for i in 0..<n where b[i].pid != me { out[b[i].pid] = Hold(path: string(b[i].path), files: Int(b[i].files), how: b[i].how) }
            DispatchQueue.main.async { guard let s = self else { return }; s.busy = false; if s.place == p { s.holds = out; s.known = true; s.onChange?() } else { s.asked = 0; s.ask(s.place) } }
        }
    }
}
