//  Ring.swift
//  Fixed-size histories. Index 0 is always the newest value.

struct Ring<T> {
    private(set) var store: ContiguousArray<T>
    private(set) var head = 0
    private(set) var count = 0
    init(_ capacity: Int, _ zero: T) { store = ContiguousArray(repeating: zero, count: capacity) }
    var capacity: Int { store.count }
    mutating func push(_ v: T) {
        head = head + 1 == store.count ? 0 : head + 1
        store[head] = v
        if count < store.count { count += 1 }
    }
    /// back = 0 is the newest value.
    @inline(__always) subscript(_ back: Int) -> T {
        get { let i = head - back; return store[i < 0 ? i + store.count : i] }
        set { let i = head - back; store[i < 0 ? i + store.count : i] = newValue }
    }
    var newest: T { self[0] }
}

/// Six short histories side by side, one per resource, for a process or an app. Most processes never do anything: a resource that has
/// stood at one value all along is kept as that value, and gets a history of its own the first time it changes.
struct Trace {
    static let length = 180
    private var store = ContiguousArray<Float>(), row = SIMD8<Int16>(repeating: -1), flat = SIMD8<Float>(repeating: 0)
    private var head = 0
    private(set) var count = 0
    private mutating func open(_ r: Int) {
        let at = store.count, v = flat[r]; row[r] = Int16(at / Trace.length); store.append(contentsOf: repeatElement(0, count: Trace.length)); if v == 0 || count == 0 { return }
        for i in 1...count { let k = head - i; store[at + (k < 0 ? k + Trace.length : k)] = v }
    }
    mutating func push(_ cpu: Float, _ memory: Float, _ gpu: Float, _ energy: Float, _ disk: Float, _ network: Float) {
        head = head + 1 == Trace.length ? 0 : head + 1
        let v = SIMD8<Float>(cpu, memory, gpu, energy, disk, network, 0, 0); if count == 0 { flat = v }
        for r in 0..<6 { if row[r] < 0 { if v[r] == flat[r] { continue }; open(r) }; store[Int(row[r]) * Trace.length + head] = v[r] }
        if count < Trace.length { count += 1 }
    }
    init() {}
    /// Processor use of several together. The other five stay at nothing.
    init(cpuOf all: [Trace]) {
        head = Trace.length - 1; let at = head; open(Resource.cpu.rawValue)
        for t in all { count = Swift.max(count, t.count); for i in 0..<t.count { store[at - i] += t.at(.cpu, i) } }
    }
    @inline(__always) func at(_ r: Resource, _ back: Int) -> Float {
        let k = Int(row[r.rawValue]); if k < 0 { return back < count ? flat[r.rawValue] : 0 }; let i = head - back; return store[k * Trace.length + (i < 0 ? i + Trace.length : i)]
    }
    func mean(_ r: Resource, _ n: Int) -> Float {
        let m = min(n, count); if m == 0 { return 0 }
        var s: Float = 0; for i in 0..<m { s += at(r, i) }; return s / Float(m)
    }
}
