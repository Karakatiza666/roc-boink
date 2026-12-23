"""Local servers for `zig build dvui-test-net` (no external network).

usage: servers.py http|ws PORTFILE [CERT KEY] [--routes FILE]
Binds 127.0.0.1 on a free port, writes the port to PORTFILE, serves (TLS when CERT and KEY
are given) and exits by itself after 300 s so it can never linger.

http: /slow?ms=N (notices a client that went away: /stats counts it), /echo, /status?code=C,
      /big?n=N, /chunked?n=N&chunks=K, /gzip, /conn, /stats, /redirect, /hops?n=K (K
      relative redirects, then 200 "hops done"), /to?loc=URL&code=C (a redirect to URL),
      /headers (the method, the request's header names lowercased and sorted, the body),
      /setcookie?c=SET-COOKIE&c=...[&to=URL] (one Set-Cookie header per `c`; a 302 to URL with
      `to`, else 200), /cookies (the request's Cookie header, "cookie: " and its value)
      /hits (the requests that a route answered, one "METHOD /path" a line),
      --routes FILE (phase 12, the apps of `zig build dvui-test-real`): a JSON object
      {"METHOD /path?query": {"status": S, "body": "...", "delay_ms": N}, ...}; a key matches
      the request line's target exactly, then without its query, then a key ending in "*"
      as a prefix (the longest). A delayed answer notices a client that went away (/stats
      counts it, as /slow).
ws:   /echo, /flood?n=N, /frag, /close?code=C&reason=R, /pingme, /count, /nopong, /refuse,
      /badframe, /big?n=N
      --routes FILE (phase 13, the chat and ticker apps of `zig build dvui-test-real`): a
      request without `Upgrade: websocket` gets its "GET /path" route as above (one request
      per connection), and /wsstats lists the Close codes clients sent ("path code" lines).
      A "WS /path" route (exact, then the longest "*" prefix) scripts a peer:
      {"refuse_first": N, "reply": {"text": ["answer", ...]}, "close": {"text": [code, "why"]}}:
      the first N upgrades are refused (503); a text message gets its replies ("*" as the key
      matches any text, "*" in an answer is the text); a "close" text makes the server close
      with that code, once per server process.
"""
import base64, gzip, hashlib, http.server, os, select, socket, ssl, struct, sys, threading, time
from urllib.parse import urlparse, parse_qs

threading.Timer(300, lambda: os._exit(0)).start()

argv = sys.argv[:]
routes = {}
if "--routes" in argv:
    k = argv.index("--routes")
    import json
    with open(argv[k + 1]) as f:
        routes = json.load(f)
    del argv[k:k + 2]
sys.argv = argv
mode, portfile = sys.argv[1], sys.argv[2]
ctx = None
if len(sys.argv) >= 5:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(sys.argv[3], sys.argv[4])

stats = {"aborted": 0}
# The requests that a route answered, in order (`/hits`).
hits = []
# Phase 13: Close codes the clients sent ("path code"), WS routes' refusals and closes so far.
ws_closes = []
ws_refused = {}
ws_closed_once = set()


def find_route(method, target):
    path = target.split("?", 1)[0]
    for key in (method + " " + target, method + " " + path):
        if key in routes:
            return routes[key]
    best = None
    for key, r in routes.items():
        if key.endswith("*") and (method + " " + target).startswith(key[:-1]):
            if best is None or len(key) > len(best[0]):
                best = (key, r)
    return best[1] if best else None
lock = threading.Lock()


def body_of(n):
    return bytes((i * 7 + 3) % 251 for i in range(n))


# ------------------------------------------------------------------------------------ http

class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def send(self, code, body, headers=()):
        self.send_response(code)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def gone(self):
        r, _, _ = select.select([self.connection], [], [], 0)
        if not r:
            return False
        try:
            # The raw socket (under TLS too): b"" once the client closed it.
            return socket.socket.recv(self.connection, 1, socket.MSG_PEEK) == b""
        except (BlockingIOError, ssl.SSLWantReadError):
            return False
        except Exception:
            return True

    def handle_any(self):
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        n = int(self.headers.get("Content-Length") or 0)
        req_body = self.rfile.read(n) if n else b""
        # A chunked request body (a request stream, `Http.body_stream`; F10).
        if (self.headers.get("Transfer-Encoding") or "").lower() == "chunked":
            while True:
                size = int(self.rfile.readline().split(b";")[0].strip() or b"0", 16)
                part = self.rfile.read(size + 2)[:size]
                if size == 0:
                    break
                req_body += part
        p = u.path
        r = find_route(self.command, self.path) if routes else None
        if r is not None:
            with lock:
                hits.append(self.command + " " + self.path)
            end = time.time() + r.get("delay_ms", 0) / 1000
            while time.time() < end:
                if self.gone():
                    with lock:
                        stats["aborted"] += 1
                    self.close_connection = True
                    return
                time.sleep(0.01)
            self.send(r.get("status", 200), r.get("body", "").encode())
        elif p == "/slow":
            end = time.time() + int(q.get("ms", "1000")) / 1000
            while time.time() < end:
                if self.gone():
                    with lock:
                        stats["aborted"] += 1
                    self.close_connection = True
                    return
                time.sleep(0.02)
            self.send(200, ("slow " + q.get("ms", "1000")).encode())
        elif p == "/echo":
            out = (self.command + "\n" + (self.headers.get("X-Test") or "") + "\n" +
                   (self.headers.get("Content-Type") or "") + "\n").encode() + req_body
            self.send(200, out, [("X-Reply", "yes")])
        elif p == "/status":
            self.send(int(q.get("code", "503")), b"status body")
        elif p == "/big":
            self.send(200, body_of(int(q["n"])))
        elif p == "/chunked":
            data = body_of(int(q["n"]))
            k = int(q.get("chunks", "7"))
            self.send_response(200)
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            step = max(1, len(data) // k)
            for i in range(0, len(data), step):
                c = data[i:i + step]
                self.wfile.write(b"%x\r\n" % len(c) + c + b"\r\n")
                self.wfile.flush()
                time.sleep(0.005)
            self.wfile.write(b"0\r\n\r\n")
        elif p == "/gzip":
            self.send(200, gzip.compress(b"hello gzip " * 1000), [("Content-Encoding", "gzip")])
        elif p == "/conn":
            self.send(200, str(self.client_address[1]).encode())
        elif p == "/stats":
            with lock:
                self.send(200, ("aborted=%d" % stats["aborted"]).encode())
        elif p == "/hits":
            with lock:
                self.send(200, "\n".join(hits).encode())
        elif p == "/redirect":
            self.send(302, b"", [("Location", "/echo")])
        elif p == "/hops":
            k = int(q.get("n", "0"))
            if k > 0:
                self.send(302, b"", [("Location", "hops?n=%d" % (k - 1))])
            else:
                self.send(200, b"hops done")
        elif p == "/to":
            self.send(int(q.get("code", "302")), b"moved", [("Location", q["loc"])])
        elif p == "/setcookie":
            hs = [("Set-Cookie", c) for c in parse_qs(u.query).get("c", [])]
            if "to" in q:
                self.send(302, b"", hs + [("Location", q["to"])])
            else:
                self.send(200, b"set", hs)
        elif p == "/cookies":
            self.send(200, ("cookie: " + (self.headers.get("Cookie") or "")).encode())
        elif p == "/headers":
            names = sorted(k.lower() for k in self.headers.keys())
            self.send(200, ("%s\n%s\n" % (self.command, " ".join(names))).encode() + req_body)
        else:
            self.send(404, b"not found")

    do_GET = do_POST = do_PUT = do_DELETE = do_PATCH = handle_any


# ------------------------------------------------------------------------------------ ws

GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


class Ws:
    def __init__(self, s):
        self.s = s
        self.buf = b""
        self.wlock = threading.Lock()

    def read(self, n):
        while len(self.buf) < n:
            d = self.s.recv(65536)
            if not d:
                raise EOFError
            self.buf += d
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def frame(self):
        b0, b1 = self.read(2)
        n = b1 & 0x7F
        if n == 126:
            n = struct.unpack(">H", self.read(2))[0]
        elif n == 127:
            n = struct.unpack(">Q", self.read(8))[0]
        mask = self.read(4) if b1 & 0x80 else None
        if mask is None:
            raise ValueError("client frame not masked")
        data = bytearray(self.read(n))
        for i in range(n):
            data[i] ^= mask[i & 3]
        return b0 & 0x80 != 0, b0 & 0x0F, bytes(data)

    def send(self, op, data=b"", fin=True, masked=False):
        h = bytes([(0x80 if fin else 0) | op])
        m = 0x80 if masked else 0
        if len(data) < 126:
            h += bytes([m | len(data)])
        elif len(data) < 65536:
            h += bytes([m | 126]) + struct.pack(">H", len(data))
        else:
            h += bytes([m | 127]) + struct.pack(">Q", len(data))
        if masked:
            h += b"\0\0\0\0"
        with self.wlock:
            self.s.sendall(h + data)

    def message(self, on_ping=True, counter=None):
        """The next data message (op, bytes); answers Pings; None on Close (echoed)."""
        parts, op0 = [], None
        while True:
            fin, op, data = self.frame()
            if op == 9:
                if counter is not None:
                    counter[0] += 1
                if on_ping:
                    self.send(10, data)
                continue
            if op == 10:
                if counter is not None:
                    counter.append(data)
                continue
            if op == 8:
                self.close_code = struct.unpack(">H", data[:2])[0] if len(data) >= 2 else 1005
                try:
                    self.send(8, data)
                except Exception:
                    pass
                return None
            if op != 0:
                op0 = op
            parts.append(data)
            if fin:
                return op0, b"".join(parts)


def serve_ws(conn):
    try:
        if ctx:
            conn = ctx.wrap_socket(conn, server_side=True)
        head = b""
        while b"\r\n\r\n" not in head:
            d = conn.recv(4096)
            if not d:
                return
            head += d
        head, rest = head.split(b"\r\n\r\n", 1)
        lines = head.decode().split("\r\n")
        path = lines[0].split(" ")[1]
        hdr = {}
        for l in lines[1:]:
            k, v = l.split(":", 1)
            hdr[k.strip().lower()] = v.strip()
        u = urlparse(path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        if routes and hdr.get("upgrade", "").lower() != "websocket":
            plain_http(conn, path, u.path)
            return
        wr = find_route("WS", u.path) if routes else None
        if wr is not None:
            with lock:
                n = ws_refused.get(u.path, 0)
                refuse = n < wr.get("refuse_first", 0)
                if refuse:
                    ws_refused[u.path] = n + 1
            if refuse:
                conn.sendall(b"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 4\r\nConnection: close\r\n\r\nbusy")
                return
        if u.path == "/refuse":
            conn.sendall(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 2\r\nConnection: close\r\n\r\nno")
            return
        accept = base64.b64encode(hashlib.sha1((hdr["sec-websocket-key"] + GUID).encode()).digest()).decode()
        proto = ""
        offered = [p.strip() for p in hdr.get("sec-websocket-protocol", "").split(",") if p.strip()]
        if "chat" in offered:
            proto = "Sec-WebSocket-Protocol: chat\r\n"
        conn.sendall(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                      "Sec-WebSocket-Accept: %s\r\n%s\r\n" % (accept, proto)).encode())
        ws = Ws(conn)
        ws.buf = rest
        p = u.path
        if p == "/flood":
            for i in range(int(q["n"])):
                ws.send(1, b"m%d" % i)
        elif p == "/frag":
            ws.send(1, b"one-", fin=False)
            ws.send(0, b"two-", fin=False)
            ws.send(9, b"mid")
            ws.send(0, b"three", fin=True)
            ws.send(2, b"\x01\x02", fin=False)
            ws.send(0, b"\x03", fin=True)
        elif p == "/close":
            ws.send(1, b"bye-soon")
            code = int(q.get("code", "1000"))
            ws.send(8, struct.pack(">H", code) + q.get("reason", "").encode())
            try:
                while True:  # until the echo
                    _, op, _ = ws.frame()
                    if op == 8:
                        break
            except Exception:
                pass
            return
        elif p == "/pingme":
            ws.send(9, b"p1")
            got = []
            while True:
                fin, op, data = ws.frame()
                if op == 10:
                    ws.send(1, b"pong ok " + data)
                    break
        elif p == "/badframe":
            ws.send(1, b"masked!", masked=True)
            time.sleep(1)
            return
        elif p == "/big":
            ws.send(2, body_of(int(q["n"])))
        if wr is not None:
            scripted_peer(ws, p, wr)
            return
        counter = [0]
        while True:
            m = ws.message(on_ping=(p != "/nopong"), counter=counter)
            if m is None:
                with lock:
                    ws_closes.append((p, getattr(ws, "close_code", None) or 0))
                return
            op, data = m
            if p == "/count" and data == b"count?":
                ws.send(1, b"pings=%d" % counter[0])
            else:
                ws.send(op, data)
    except (EOFError, ConnectionError, ssl.SSLError, OSError, ValueError):
        pass
    finally:
        try:
            conn.close()
        except Exception:
            pass


def plain_http(conn, target, path):
    """A plain HTTP request on the ws port (phase 13): its route, or /wsstats."""
    if path == "/wsstats":
        with lock:
            body = "".join("%s %d\n" % c for c in ws_closes).encode()
        status = 200
    else:
        r = find_route("GET", target)
        if r is None:
            status, body = 404, b"not found"
        else:
            time.sleep(r.get("delay_ms", 0) / 1000)
            status, body = r.get("status", 200), r.get("body", "").encode()
    conn.sendall(b"HTTP/1.1 %d X\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % (status, len(body)) + body)


def scripted_peer(ws, path, wr):
    """A "WS /path" route's peer (phase 13): replies, closes, and the client's Close code."""
    ws.close_code = None
    while True:
        m = ws.message()
        if m is None:
            with lock:
                ws_closes.append((path, ws.close_code))
            return
        op, data = m
        text = data.decode("utf-8", "replace")
        close = wr.get("close", {}).get(text)
        if close is not None:
            with lock:
                fire = (path, text) not in ws_closed_once
                ws_closed_once.add((path, text))
            if fire:
                ws.send(8, struct.pack(">H", close[0]) + close[1].encode())
                try:
                    while True:  # until the echo
                        _, op, _ = ws.frame()
                        if op == 8:
                            break
                except Exception:
                    pass
                return
        replies = wr.get("reply", {})
        for a in replies.get(text, replies.get("*", [])):
            ws.send(1, a.replace("*", text).encode())


def main():
    if mode == "http":
        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        srv.daemon_threads = True
        if ctx:
            srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
        port = srv.server_address[1]
        open(portfile + ".tmp", "w").write(str(port))
        os.rename(portfile + ".tmp", portfile)
        srv.serve_forever()
    else:
        srv = socket.create_server(("127.0.0.1", 0))
        port = srv.getsockname()[1]
        open(portfile + ".tmp", "w").write(str(port))
        os.rename(portfile + ".tmp", portfile)
        while True:
            c, _ = srv.accept()
            threading.Thread(target=serve_ws, args=(c,), daemon=True).start()


main()
