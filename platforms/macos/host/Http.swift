// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// HTTP requests (`Http.send!`, kind 1 of `Host.call!`; step M12), performed off the main
// thread by URLSession. Adapted from upstream's host/Http.swift (roc-native-macos), with the
// engine's task layer in place of upstream's effect protocol.
//
// The threading model:
//
// - The engine and the Roc tasks run only on the main thread. A task that sends a request
//   calls `boink_host_http_start` from its fiber (main thread) and waits; the engine times
//   the request out itself (a scheduler timer, `tasks.zig`) and calls `boink_host_http_cancel`
//   when the task is canceled or the timeout ran out.
// - URLSession performs the request. Its delegate runs on `queue`, a private serial
//   OperationQueue. State that queue owns (`transfers`) is touched only there; the main
//   thread's state (`flights`) only on the main thread. The two meet in two places: main
//   hands a task over with `queue.addOperation` (which also resumes it, so no callback can
//   precede the hand-over), and the queue hands a finished, fully encoded answer back with
//   `DispatchQueue.main.async`.
// - On the main thread an answer enters the engine only if its flight is still tracked:
//   cancel (a canceled task, a timeout, teardown) untracks first, so a late completion is
//   dropped before it reaches the engine. It enters through `Host.turn`, so the answer is a
//   turn of its own: it never re-enters the engine from inside `boink_host_http_start`.
//
// The request, from core `Http`: `METHOD URL` and then one `name\tvalue` line for each
// header, separated by `\n`. A name that starts with `boink-` is a directive (rule H6), never
// sent: `boink-max-bytes` (the request's `max_bytes`), `boink-redirect` (`follow`: at most
// 20, http(s) only, `authorization` dropped when the origin changes; `error`: a redirect is
// the network error `redirect`; `manual`: the 3xx itself), `boink-file` (the engine puts the
// picked file's path there: an upload from the file; with `boink-file-range` `START\tLEN`
// after it, at most LEN bytes of the file from byte START), `boink-init` (the web's own fetch
// options: ignored, one line on standard error per run); any other is dropped
// except `boink-credentials` `include`: the request sends and keeps cookies (a second
// URLSession with a cookie storage of its own, in memory for the run; `Omit` and the default use
// the first, which has none). The Blitz host follows the same rules (`hostio/http.rs`). The
// answer, for `boink_engine_http_done`:
// status 0 a network error with its message, else the HTTP status with the response headers
// (names lowercased and sorted, as `name\tvalue\n` lines), then `boink-url\t` the final URL,
// and the body bytes.

import Foundation
import BoinkEngine

// MARK: - Bounds

/// The largest response body read when the request names no `max_bytes` (desktop: 256 MiB).
let maxHttpBodyBytes = 256 << 20

/// Fetch's redirect limit.
let maxHttpRedirects = 20

/// URLSession's own idle timeout: the request's `timeout_ms` is the engine's timer, so it
/// answers `Timeout` exactly when asked; this one only ends a transfer that is stuck for good.
let httpIdleSeconds: TimeInterval = 600

// MARK: - The request, as plain Swift data

struct HttpRequest {
    let method: String
    let url: String
    let headers: [(String, String)]
    let body: Data
    let maxBytes: Int
    /// `boink-redirect`: "follow", "error" or "manual".
    let redirect: String
    /// `boink-file`: the picked file to upload in place of `body`.
    let filePath: String?
    /// `boink-file-range`: the part of the file to upload (`Http.file_part_body`), nil for all of it.
    let fileRange: (start: UInt64, length: UInt64)?
    /// `boink-credentials` `include`: the request goes through the session that keeps cookies.
    let credentials: Bool

    /// `text` is `METHOD URL` and `name\tvalue` header lines.
    init(text: String, body: Data) {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let first = lines.isEmpty ? "" : lines.removeFirst()
        if let space = first.firstIndex(of: " ") {
            method = String(first[..<space])
            url = String(first[first.index(after: space)...])
        } else {
            method = first.isEmpty ? "GET" : first
            url = ""
        }
        var headers: [(String, String)] = []
        var maxBytes = maxHttpBodyBytes
        var redirect = "follow"
        var filePath: String?
        var fileRange: (start: UInt64, length: UInt64)?
        var credentials = false
        for line in lines {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let name = String(line[..<tab])
            let value = String(line[line.index(after: tab)...])
            switch name {
            case "boink-max-bytes": maxBytes = max(0, Int(value) ?? maxHttpBodyBytes)
            case "boink-redirect": redirect = value
            case "boink-file": filePath = value
            case "boink-file-range":
                let parts = value.split(separator: "\t").compactMap { UInt64($0) }
                if parts.count == 2 { fileRange = (parts[0], parts[1]) }
            case "boink-credentials": credentials = value == "include"
            case "boink-init" where !httpInitLogged:
                httpInitLogged = true
                FileHandle.standardError.write(Data("[host] http: the Http.web options (boink-init) are the web's own; ignored\n".utf8))
            default: if !name.hasPrefix("boink-") { headers.append((name, value)) }
            }
        }
        self.headers = headers
        self.maxBytes = maxBytes
        self.redirect = redirect
        self.filePath = filePath
        self.fileRange = fileRange
        self.credentials = credentials
        self.body = body
    }

    /// The URLRequest, or nil when the URL is not an absolute http(s) URL. A native app has
    /// no page origin and no cache to keep: the session is ephemeral, and the request does not touch
    /// cookies unless it says `credentials(Include)` (then the cookie session takes it).
    func urlRequest() -> URLRequest? {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", u.host != nil else {
            return nil
        }
        var q = URLRequest(url: u)
        q.httpMethod = method
        for (name, value) in headers { q.addValue(value, forHTTPHeaderField: name) }
        if method != "GET" && method != "HEAD" && !body.isEmpty && filePath == nil { q.httpBody = body }
        q.cachePolicy = .reloadIgnoringLocalCacheData
        q.httpShouldHandleCookies = credentials
        q.timeoutInterval = httpIdleSeconds
        return q
    }
}

/// True when the app's grants allow a redirect to `url` (always for an app without grants):
/// the guard in Roc sees only the first URL of a request.
private func redirectGranted(_ url: URL) -> Bool {
    let bytes = Array(url.absoluteString.utf8)
    return bytes.withUnsafeBufferPointer { boink_engine_redirect_allowed($0.baseAddress, $0.count) } != 0
}

private func originText(_ url: URL) -> String {
    let port = url.port.map { ":\($0)" } ?? ""
    return "\(url.scheme ?? "")://\(url.host ?? "")\(port)"
}

/// At most `range.length` bytes of the file at `path` from byte `range.start` (fewer at its end, none
/// past it), or nil when the file cannot be read.
func filePart(_ path: String, _ range: (start: UInt64, length: UInt64)) -> Data? {
    guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? handle.close() }
    do {
        try handle.seek(toOffset: range.start)
        return try handle.read(upToCount: Int(clamping: range.length)) ?? Data()
    } catch {
        return nil
    }
}

/// `boink-init` was logged (main thread).
var httpInitLogged = false

/// What the engine is given: `boink_engine_http_done`'s arguments.
struct HttpAnswer {
    let status: UInt16
    let head: [UInt8]
    let body: Data

    static func failure(_ message: String) -> HttpAnswer { HttpAnswer(status: 0, head: Array(message.utf8), body: Data()) }
}

/// One request in flight, owned by the main thread.
final class HttpFlight {
    var task: URLSessionTask?
}

// MARK: - The transport

/// The URLSession and its delegate. Everything below `start` runs on `queue` (except the
/// main thread's `flights` and the entries `start`, `cancel`, `cancelAll`).
final class HttpTransport: NSObject, URLSessionDataDelegate {
    /// What the queue keeps for one task: plain data, owned by the queue.
    final class Transfer {
        let id: UInt32
        let flight: HttpFlight
        let maxBytes: Int
        let redirect: String
        var body = Data()
        var redirects = 0
        var failure: String?
        init(id: UInt32, flight: HttpFlight, maxBytes: Int, redirect: String) {
            self.id = id
            self.flight = flight
            self.maxBytes = maxBytes
            self.redirect = redirect
        }
    }

    let queue: OperationQueue
    /// By task: task identifiers are per session, and there are two.
    private var transfers: [ObjectIdentifier: Transfer] = [:]
    private lazy var session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: queue)
    /// The session of `credentials(Include)` requests (F12): an `HTTPCookieStorage` of its own,
    /// in memory for the run (an ephemeral configuration's storage is private to it and is never
    /// written to disk, so no cookie outlives the run or reaches `HTTPCookieStorage.shared`),
    /// which accepts every cookie (a native app has no main document to be the domain of).
    private lazy var cookieSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = true
        c.httpCookieAcceptPolicy = .always
        c.httpCookieStorage?.cookieAcceptPolicy = .always
        return URLSession(configuration: c, delegate: self, delegateQueue: queue)
    }()
    private var live = false
    /// Set by `cancelAll` (main thread): the session is invalidated and takes no task.
    private var stopped = false

    /// Main thread: the requests that were started and have not answered or been canceled.
    private var flights: [UInt32: HttpFlight] = [:]
    /// The host whose turn an answer is (set once, main thread).
    weak var host: Host?

    /// The requests in flight (main thread).
    var pending: Int { flights.count }

    override init() {
        queue = OperationQueue()
        queue.name = "boink.http"
        queue.maxConcurrentOperationCount = 1
        super.init()
    }

    // MARK: Main thread

    /// `boink_host_http_start`: track the flight, then hand the task to the queue.
    func start(id: UInt32, _ request: HttpRequest) {
        let flight = HttpFlight()
        flights[id] = flight
        guard let q = request.urlRequest() else {
            // Answered one turn later, through the same tracked path (the engine is still
            // inside the call that started the request).
            let answer = HttpAnswer.failure("not an absolute http(s) URL: \(request.url)")
            DispatchQueue.main.async { self.finish(id, flight, answer) }
            return
        }
        if stopped {
            // After `cancelAll` the session is invalidated: a late start fails, one turn later.
            let answer = HttpAnswer.failure("the HTTP transport is stopped")
            DispatchQueue.main.async { self.finish(id, flight, answer) }
            return
        }
        var part: Data?
        if let path = request.filePath, let range = request.fileRange {
            guard let bytes = filePart(path, range) else {
                let answer = HttpAnswer.failure("files: cannot read the file")
                DispatchQueue.main.async { self.finish(id, flight, answer) }
                return
            }
            part = bytes
        }
        live = true
        let s = request.credentials ? cookieSession : session
        let task: URLSessionTask
        if let part {
            task = s.uploadTask(with: q, from: part)
        } else if let path = request.filePath {
            task = s.uploadTask(with: q, fromFile: URL(fileURLWithPath: path))
        } else {
            task = s.dataTask(with: q)
        }
        flight.task = task
        let transfer = Transfer(id: id, flight: flight, maxBytes: request.maxBytes, redirect: request.redirect)
        queue.addOperation {
            self.transfers[ObjectIdentifier(task)] = transfer
            task.resume()
        }
    }

    /// `boink_host_http_cancel`: untrack first, then stop the transfer. Its completion still
    /// arrives on the main thread, finds no flight and is dropped.
    func cancel(id: UInt32) {
        guard let flight = flights.removeValue(forKey: id) else { return }
        flight.task?.cancel()
    }

    /// Teardown: nothing in flight is delivered afterwards.
    func cancelAll() {
        for flight in flights.values { flight.task?.cancel() }
        flights.removeAll()
        if live {
            session.invalidateAndCancel()
            cookieSession.invalidateAndCancel()
        }
        stopped = true
    }

    /// An answer from the transfer queue (or a refused URL), on the main thread. It enters
    /// the engine only if this very flight is still tracked, as a turn of its own.
    private func finish(_ id: UInt32, _ flight: HttpFlight, _ answer: HttpAnswer) {
        guard flights[id] === flight else { return }
        flights.removeValue(forKey: id)
        guard let host else { return }
        host.turn(.event) {
            answer.head.withUnsafeBufferPointer { head in
                answer.body.withUnsafeBytes { (body: UnsafeRawBufferPointer) in
                    boink_engine_http_done(id, answer.status, head.baseAddress, head.count, body.bindMemory(to: UInt8.self).baseAddress, body.count)
                }
            }
            return 1
        }
    }

    // MARK: Transfer queue

    private func deliver(_ transfer: Transfer, _ answer: HttpAnswer) {
        let id = transfer.id
        let flight = transfer.flight
        DispatchQueue.main.async { self.finish(id, flight, answer) }
    }

    private func tooLarge(_ transfer: Transfer) -> String {
        "BodyTooLarge: the response body is larger than \(transfer.maxBytes) bytes"
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let transfer = transfers[ObjectIdentifier(dataTask)] else { completionHandler(.cancel); return }
        if response.expectedContentLength > Int64(transfer.maxBytes) {
            transfer.failure = tooLarge(transfer)
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let transfer = transfers[ObjectIdentifier(dataTask)], transfer.failure == nil else { return }
        if transfer.body.count + data.count > transfer.maxBytes {
            transfer.failure = tooLarge(transfer)
            dataTask.cancel()
            return
        }
        transfer.body.append(data)
    }

    /// `boink-redirect`: `manual` answers the 3xx itself; `error` fails the request; `follow`
    /// follows, as Fetch does, to http(s) only and at most `maxHttpRedirects` times, without
    /// `authorization` once the origin changes.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let transfer = transfers[ObjectIdentifier(task)] else { completionHandler(nil); return }
        if transfer.redirect == "manual" { completionHandler(nil); return }
        transfer.redirects += 1
        let scheme = request.url?.scheme?.lowercased()
        if transfer.redirect == "error" {
            transfer.failure = "redirect"
        } else if scheme != "http" && scheme != "https" {
            transfer.failure = "RedirectNotHttp"
        } else if transfer.redirects > maxHttpRedirects {
            transfer.failure = "TooManyHttpRedirects"
        } else if let target = request.url, !redirectGranted(target) {
            transfer.failure = "not granted: redirect to \(originText(target))"
        } else {
            var next = request
            let from = response.url, to = request.url
            if from?.scheme != to?.scheme || from?.host != to?.host || from?.port != to?.port {
                next.setValue(nil, forHTTPHeaderField: "Authorization")
            }
            completionHandler(next)
            return
        }
        completionHandler(nil)
        task.cancel()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse, completionHandler: @escaping (CachedURLResponse?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let transfer = transfers.removeValue(forKey: ObjectIdentifier(task)) else { return }
        if let failure = transfer.failure {
            deliver(transfer, .failure(failure))
        } else if let error {
            // A canceled task's completion is delivered like any other; the main thread
            // drops it, since `cancel` untracked the flight first.
            deliver(transfer, .failure(error.localizedDescription))
        } else if let response = task.response as? HTTPURLResponse {
            deliver(transfer, HttpTransport.answer(response, transfer.body))
        } else {
            deliver(transfer, .failure("no HTTP response"))
        }
    }

    /// The answer of a response: its status, the headers as `name\tvalue\n` lines (names
    /// lowercased and sorted, as Fetch's `Headers` iterates them), the final URL as the line
    /// `boink-url`, and the body bytes.
    static func answer(_ response: HTTPURLResponse, _ body: Data) -> HttpAnswer {
        var headers: [(String, String)] = []
        for (key, value) in response.allHeaderFields {
            headers.append((String(describing: key).lowercased(), String(describing: value)))
        }
        headers.sort { $0.0 < $1.0 }
        var head = ""
        for (name, value) in headers { head += "\(name)\t\(value)\n" }
        head += "boink-url\t\(response.url?.absoluteString ?? "")\n"
        return HttpAnswer(status: UInt16(clamping: response.statusCode), head: Array(head.utf8), body: body)
    }
}

/// The one transport of the process.
let http = HttpTransport()

// MARK: - Host callbacks (boink_engine.h)

/// Start request `id` (`Http.send!`): called on the main thread, from a task's fiber.
@_cdecl("boink_host_http_start")
public func boinkHostHttpStart(_ id: UInt32, _ req: UnsafePointer<UInt8>?, _ reqLen: Int, _ body: UnsafePointer<UInt8>?, _ bodyLen: Int) {
    let text = (req != nil && reqLen > 0) ? String(decoding: UnsafeBufferPointer(start: req, count: reqLen), as: UTF8.self) : ""
    let data = (body != nil && bodyLen > 0) ? Data(UnsafeBufferPointer(start: body, count: bodyLen)) : Data()
    http.start(id: id, HttpRequest(text: text, body: data))
}

/// Request `id` is not wanted any more: stop the transfer, answer nothing.
@_cdecl("boink_host_http_cancel")
public func boinkHostHttpCancel(_ id: UInt32) {
    http.cancel(id: id)
}
