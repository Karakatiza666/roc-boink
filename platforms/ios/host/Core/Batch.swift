// One batch as owned bytes: the records and the arena are Swift copies, never the engine's memory.

public struct Batch {
    private let records: [UInt8]
    private let arena: [UInt8]

    public init(records: [UInt8], arena: [UInt8]) throws {
        try need(records.count % Wire.recordSize == 0, "records: \(records.count) bytes, not a multiple of \(Wire.recordSize)")
        self.records = records
        self.arena = arena
    }

    public var count: Int { records.count / Wire.recordSize }

    /// Field `f` (0 code, 1 a, 2 b, 3 c, 4 d, 5 s1_off, 6 s1_len, 7 s2_off, 8 s2_len, 9 pad) of record `k`, as an unsigned value.
    public func word(_ k: Int, _ f: Int) -> Int {
        let o = k * Wire.recordSize + f * 4
        return Int(UInt32(records[o]) | UInt32(records[o + 1]) << 8 | UInt32(records[o + 2]) << 16 | UInt32(records[o + 3]) << 24)
    }

    /// The 64-bit block handle of record `k` (byte 40): index in the low 32 bits, generation above.
    public func block(_ k: Int) -> UInt64 {
        let o = k * Wire.recordSize + 40
        var v: UInt64 = 0
        for i in 0..<8 { v |= UInt64(records[o + i]) << (8 * UInt64(i)) }
        return v
    }

    /// The UTF-8 text of a string field pair of record `k` (`f` 5 for s1, 7 for s2).
    public func str(_ k: Int, _ f: Int) throws -> String {
        let off = word(k, f)
        let len = word(k, f + 1)
        try need(off + len <= arena.count, "record \(k): string out of the arena")
        return try Batch.utf8(arena[off..<(off + len)], "record \(k): string is not UTF-8")
    }

    /// The bytes as a String, or a WireError when they are not UTF-8 (a lossy decode changes the bytes).
    static func utf8(_ bytes: ArraySlice<UInt8>, _ why: String) throws -> String {
        let s = String(decoding: bytes, as: UTF8.self)
        try need(s.utf8.elementsEqual(bytes), why)
        return s
    }
}

/// One turn of turns.bin: the record bytes and the arena bytes.
public struct CorpusTurn {
    public let records: [UInt8]
    public let arena: [UInt8]
}

/// turns.bin (boink_mobile.h "Conformance corpus"): BMOB, version, turn count, then each turn.
public func readTurns(_ data: [UInt8]) throws -> [CorpusTurn] {
    func u32(_ o: Int) -> Int { Int(UInt32(data[o]) | UInt32(data[o + 1]) << 8 | UInt32(data[o + 2]) << 16 | UInt32(data[o + 3]) << 24) }
    try need(data.count >= 12 && String(decoding: data[0..<4], as: UTF8.self) == Wire.corpusMagic, "turns.bin: no BMOB magic")
    try need(u32(4) == Wire.version, "turns.bin: wire version \(u32(4))")
    let n = u32(8)
    var at = 12
    var out: [CorpusTurn] = []
    for t in 0..<n {
        try need(at + 8 <= data.count, "turn \(t): truncated")
        let count = u32(at)
        let alen = u32(at + 4)
        at += 8
        let rlen = count * Wire.recordSize
        try need(at + rlen + alen <= data.count, "turn \(t): truncated")
        out.append(CorpusTurn(records: Array(data[at..<(at + rlen)]), arena: Array(data[(at + rlen)..<(at + rlen + alen)])))
        at += rlen + alen
    }
    try need(at == data.count, "turns.bin: \(data.count - at) bytes after the last turn")
    return out
}
