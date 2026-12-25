//  Tape.swift
//  Records what the engine saw and plays it back, so two versions of a screen can be drawn from exactly the same moments.
//  EngineRoom --render <folder> --tape <file> plays one, and --render <folder> --keep-tape <file> --seconds 130 --pace 1 makes one.

import EngineC
import Foundation

/// Plain C structures, stored as they lie in memory.
protocol Raw: Codable {}
extension Raw {
    public init(from d: Decoder) throws {
        let b = try d.singleValueContainer().decode(Data.self); guard b.count == MemoryLayout<Self>.size else { throw CocoaError(.coderReadCorrupt) }
        let p = UnsafeMutablePointer<Self>.allocate(capacity: 1); defer { p.deallocate() }; _ = b.withUnsafeBytes { memcpy(p, $0.baseAddress!, b.count) }; self = p.pointee
    }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(withUnsafeBytes(of: self) { Data($0) }) }
}
extension er_memory: @retroactive Encodable, @retroactive Decodable, Raw {}
extension er_gpu: @retroactive Encodable, @retroactive Decodable, Raw {}
extension er_battery: @retroactive Encodable, @retroactive Decodable, Raw {}
extension er_fan: @retroactive Encodable, @retroactive Decodable, Raw {}
extension Heat: Raw {}
extension Tick: Codable {
    private enum K: CodingKey { case host, procs, born, connections, cost }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self), b = try c.decode(Data.self, forKey: .procs), n = b.count / MemoryLayout<ProcSample>.stride
        self.init(host: try c.decode(HostSample.self, forKey: .host), procs: b.withUnsafeBytes { p in (0..<n).map { p.loadUnaligned(fromByteOffset: $0 * MemoryLayout<ProcSample>.stride, as: ProcSample.self) } },
                  born: try c.decode([Int32: Identity].self, forKey: .born), connections: try c.decodeIfPresent([Connection].self, forKey: .connections), cost: try c.decode(Double.self, forKey: .cost))
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: K.self); try c.encode(host, forKey: .host); try c.encode(procs.withUnsafeBytes { Data($0) }, forKey: .procs)
        try c.encode(born, forKey: .born); try c.encodeIfPresent(connections, forKey: .connections); try c.encode(cost, forKey: .cost)
    }
}

enum Tape {
    static var kept: [Tick] = []
    static func save(_ path: String) { let e = PropertyListEncoder(); e.outputFormat = .binary; do { try (try e.encode(kept) as NSData).compressed(using: .lzfse).write(toFile: path) } catch { print("tape not saved: \(error)") } }
    static func load(_ path: String) -> [Tick] {
        do { return try PropertyListDecoder().decode([Tick].self, from: (try NSData(contentsOfFile: path)).decompressed(using: .lzfse) as Data) } catch { print("tape not read: \(error)"); return [] }
    }
}
