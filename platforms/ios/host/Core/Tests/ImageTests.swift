// The rules and the disk cache of remote images (Core/ImageCache.swift).
import Foundation

func imageTests() {
    test("image rules") {
        check(ImageRules.remoteURL("https://example.com/a.png?w=1") != nil, "https is remote")
        check(ImageRules.remoteURL("HTTP://10.0.2.2:8766/a.png") != nil, "http is remote")
        for bad in ["", "a.png", "file:///etc/hosts", "data:image/png;base64,AA==", "https://"] {
            check(ImageRules.remoteURL(bad) == nil, "refused: \(bad)")
        }
        check(ImageRules.noStore("private, No-Store"), "no-store")
        check(!ImageRules.noStore("max-age=60") && !ImageRules.noStore(nil), "storable")
        same(ImageRules.decodeSide(width: 100, height: 100, boxWidth: 300, boxHeight: 300), 100, "never enlarged")
        same(ImageRules.decodeSide(width: 3000, height: 2000, boxWidth: 300, boxHeight: nil), 300, "width only")
        same(ImageRules.decodeSide(width: 3000, height: 2000, boxWidth: 600, boxHeight: 100), 150, "the tighter side")
        same(ImageRules.decodeSide(width: 100, height: 4000, boxWidth: 100, boxHeight: nil), 4000, "a tall image keeps its width")
        same(ImageRules.decodeSide(width: 10000, height: 10000, boxWidth: nil, boxHeight: nil), 4096, "the cap")
        check(ImageRules.fileName("https://a/1") != ImageRules.fileName("https://a/2"), "a name for each URL")
    }
    test("image log") {
        let url = "https://me:secret@example.com:8/a/b.png?token=secret#secret"
        same(ImageRules.logLine(debug: true, url, "1x1 of 2x2"), "boink image: https://example.com:8/a/b.png: 1x1 of 2x2", "no query, fragment or user")
        same(ImageRules.logLine(debug: true, url, "no \(url)"), "boink image: https://example.com:8/a/b.png: no https://example.com:8/a/b.png", "a quoted URL")
        same(ImageRules.logLine(debug: true, "a.png?token=secret", "bad a.png?token=secret"), "boink image: (not an http URL): bad (not an http URL)", "not http")
        same(ImageRules.logLine(debug: true, "http://h/a", "at http://h/b?token=secret"), "boink image: http://h/a: at http://h/b", "another URL")
        check(ImageRules.logLine(debug: false, url, "status 404") == nil, "a release build logs nothing")
    }
    test("image disk cache") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("boink-images-\(ProcessInfo.processInfo.processIdentifier)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let disk = ImageDisk(dir: dir, maxTotal: 250)
        let body = Data(repeating: 7, count: 100)
        check(disk.read("a") == nil, "empty")
        disk.write("a", body)
        same(ImageDisk(dir: dir).read("a"), body, "kept for a new cache")
        disk.drop("a")
        check(disk.read("a") == nil, "dropped")
        func age(_ url: String, _ seconds: Double) {
            let path = dir.appendingPathComponent(ImageRules.fileName(url)).path
            try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: path)
        }
        disk.write("a", body)
        age("a", 1000)
        disk.write("b", body)
        age("b", 2000)
        _ = disk.read("a") // a use
        disk.write("c", body)
        check(disk.read("a") != nil && disk.read("c") != nil, "the used and the new stay")
        check(disk.read("b") == nil, "the oldest use left")
    }
}
