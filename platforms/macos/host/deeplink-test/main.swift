// The unit test of the scheme URL mapping (RT13): every vector of tests/deeplink/cases.tsv (the
// Blitz host's test reads the same file) and the length bound. `scripts/macos.sh deeplink` builds
// it with ../Deeplink.swift and runs it; `swiftc` is Mac-only. Exit 0 passed, 1 failed.

import Foundation

let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "tests/deeplink/cases.tsv"
guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
    print("deeplink-test: cannot read \(path)")
    exit(2)
}
var failures = 0
var count = 0
for line in text.split(separator: "\n", omittingEmptySubsequences: true) where !line.hasPrefix("#") {
    // The last tab ends the input; a tab may be in the input.
    guard let tab = line.lastIndex(of: "\t") else {
        print("deeplink-test: no tab in \(line)")
        failures += 1
        continue
    }
    let input = line[line.startIndex..<tab].replacingOccurrences(of: "\\n", with: "\n")
    let want = String(line[line.index(after: tab)...])
    var got = "-"
    if case .success(let route) = Deeplink.map(input) { got = route }
    count += 1
    if got != want {
        print("FAIL map(\(input.debugDescription)) = \(got), want \(want)")
        failures += 1
    }
}
if count < 25 {
    print("FAIL only \(count) vectors")
    failures += 1
}
// The line that holds the empty input (a tab and `-`) is a vector too: it is dropped.
if case .success = Deeplink.map("") {
    print("FAIL the empty URL is mapped")
    failures += 1
}
let long = "notes://posts/" + String(repeating: "a", count: Deeplink.maxLength)
if case .success = Deeplink.map(long) {
    print("FAIL a URL over 2048 bytes is mapped")
    failures += 1
}
let fits = "notes://p/" + String(repeating: "a", count: Deeplink.maxLength - "notes://p/".utf8.count)
if case .failure = Deeplink.map(fits) {
    print("FAIL a URL of 2048 bytes is dropped")
    failures += 1
}
print(failures == 0 ? "deeplink-test: pass (\(count) vectors)" : "deeplink-test: \(failures) failures")
exit(failures == 0 ? 0 : 1)
