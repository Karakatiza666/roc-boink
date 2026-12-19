// A small test harness: failures are counted and printed, the run ends with the count.
import Foundation

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0

func check(_ ok: Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok {
        failures += 1
        print("FAIL: \(what())")
    }
}

func same<T: Equatable>(_ got: T, _ want: T, _ what: @autoclosure () -> String) {
    check(got == want, "\(what()): got \(got), want \(want)")
}

func readText(_ path: String) -> String {
    guard let d = FileManager.default.contents(atPath: path) else {
        print("FAIL: no file \(path)")
        failures += 1
        exit(1)
    }
    return String(decoding: d, as: UTF8.self)
}

func readBytes(_ path: String) -> [UInt8] {
    guard let d = FileManager.default.contents(atPath: path) else {
        print("FAIL: no file \(path)")
        failures += 1
        exit(1)
    }
    return [UInt8](d)
}

func lines(_ text: String) -> [String] { text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) }

/// Runs `body` as the test `name`; prints the name and the failures that it added.
func test(_ name: String, _ body: () throws -> Void) {
    let before = failures
    do { try body() } catch {
        failures += 1
        print("FAIL: \(name): \(error)")
    }
    print((failures == before ? "ok   " : "FAIL ") + name)
}

extension J {
    subscript(_ key: String) -> J? {
        if case .obj(let kv) = self { return kv.last { $0.0 == key }?.1 }
        return nil
    }

    var array: [J] {
        if case .arr(let a) = self { return a }
        return []
    }

    var string: String? {
        if case .str(let s) = self { return s }
        return nil
    }

    var number: Double? {
        switch self {
        case .int(let n): return Double(n)
        case .uint(let n): return Double(n)
        case .double(let d): return d
        default: return nil
        }
    }

    var flag: Bool {
        if case .bool(let b) = self { return b }
        return false
    }
}
