#!/usr/bin/env python3
"""`pf.WebSocket` of an Android app on a device.

  websocket.py SERIAL APK [ITEM...]   (device.py runs the same items as the group socket)

APK is the APK of tests/android/socket_tpl (scripts/android-device.sh builds it as socket.apk). ITEM: one of ITEMS (default: all).
Each item prints PASS or FAIL; the exit code is 1 when one failed. The servers run here, and `adb reverse` gives them to the
device as 127.0.0.1:8791 (ws) and localhost:8792 (wss, with a certificate that no system trusts). The end removes both.

To add an item: a method `t_NAME` of Run and its name in ITEMS and in tests/android/device.py (SOCKET_ITEMS).
"""
import base64
import hashlib
import os
import queue
import socket
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ITEMS = ["talk", "close", "ended", "stop", "away", "tls"]
PORTS = {"ws": 8791, "wss": 8792}


def load(name, path):
    import importlib.util
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, path))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


device = sys.modules.get("device") or load("device", "device.py")
Fail = device.Fail


class Server:
    """An echo server. `said` has each frame of the client as (opcode, bytes), and "gone" when its connection ended."""

    def __init__(self, tls=None, port=0):
        self.said = queue.Queue()
        self.tls = tls
        self.listener = socket.create_server(("127.0.0.1", port))
        self.port = self.listener.getsockname()[1]
        self.conn = None
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                s, _ = self.listener.accept()
            except OSError:
                return
            try:
                if self.tls:
                    s = self.tls.wrap_socket(s, server_side=True)
                self.talk(s)
            except (OSError, EOFError, ssl.SSLError):
                pass
            self.said.put("gone")
            s.close()

    def read(self, f, n):
        b = f.read(n)
        if len(b) != n:
            raise EOFError
        return b

    def talk(self, s):
        f = s.makefile("rb")
        head = b""
        while not head.endswith(b"\r\n\r\n"):
            head += self.read(f, 1)
        fields = dict(l.split(": ", 1) for l in head.decode().split("\r\n")[1:] if ": " in l)
        key = base64.b64encode(hashlib.sha1((fields["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        self.head = fields
        s.sendall(f"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {key}\r\nSec-WebSocket-Protocol: chat\r\n\r\n".encode())
        self.conn = s
        while True:
            first, second = self.read(f, 2)
            n = second & 127
            if n == 126:
                n = struct.unpack(">H", self.read(f, 2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self.read(f, 8))[0]
            mask = self.read(f, 4)
            body = bytes(b ^ mask[k & 3] for k, b in enumerate(self.read(f, n)))
            self.said.put((first & 15, body))
            self.send(first & 15, body)
            if first & 15 == 8:
                return

    def send(self, op, body):
        n = len(body)
        size = bytes([n]) if n < 126 else struct.pack(">BH", 126, n) if n < 65536 else struct.pack(">BQ", 127, n)
        self.conn.sendall(bytes([128 | op]) + size + body)

    def next(self, what, timeout=8):
        try:
            return self.said.get(timeout=timeout)
        except queue.Empty:
            raise Fail(f"{what}: the server heard nothing") from None

    def close(self):
        self.listener.close()
        if self.conn:
            self.conn.close()


def certificate():
    """A server context with a new certificate for localhost that signed itself."""
    with tempfile.TemporaryDirectory() as d:
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost",
                        "-keyout", f"{d}/key", "-out", f"{d}/cert"], check=True, capture_output=True)
        c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        c.load_cert_chain(f"{d}/cert", f"{d}/key")
        return c


class Run:
    def __init__(self, d, _=None):
        self.d = d
        self.server = None

    def item(self, name):
        kind = "wss" if name == "tls" else "ws"
        port = f"tcp:{PORTS[kind]}"
        if port in self.d.adb("reverse", "--list"):
            raise Fail(f"{port} is forwarded already: another run on this device")
        self.server = Server(certificate() if kind == "wss" else None)
        self.d.adb("reverse", port, f"tcp:{self.server.port}")
        try:
            self.d.launch(cold=True)
            self.d.logcat("-c")
            pid = self.d.pid()
            note = getattr(self, "t_" + name)()
            if self.d.pid() != pid:
                raise Fail("the process ended")
            self.d.no_crash(pid)
            return note
        finally:
            self.d.adb("reverse", "--remove", port, check=False)
            self.server.close()

    def reads(self, text, what, timeout=10):
        self.d.wait_texts(lambda t: text in t, f"{what}: no text {text!r}", timeout)

    def open(self):
        self.d.tap("Open")
        self.reads("open 'chat'", "Open")

    # ------------------------------------------------------------ items

    def t_talk(self):
        """A text and 70,000 bytes go to the server and back; the handshake has the protocols and the header."""
        self.open()
        got = {k: self.server.head.get(k) for k in ("Sec-WebSocket-Protocol", "X-Test")}
        if got != {"Sec-WebSocket-Protocol": "chat, other", "X-Test": "yes"}:
            raise Fail(f"the handshake has {got}")
        self.d.tap("Text")
        self.reads("text hello", "Text")
        self.d.tap("Bytes")
        self.reads("bytes 70000, sum 490000", "Bytes")
        self.d.tap("Amount")
        self.reads("waits 0", "Amount")
        return "both kinds came back"

    def t_close(self):
        """`close!` with a code and a reason; a bad code closes nothing."""
        self.open()
        self.d.tap("Bad close")
        self.reads("invalid close: 1005", "Bad close")
        self.d.tap("Close")
        self.reads("closed 4000 'done' by this end", "Close")
        said = self.server.next("Close")
        if said != (8, struct.pack(">H", 4000) + b"done"):
            raise Fail(f"the server heard {said}")
        return "4000 at both ends"

    def t_ended(self):
        """The server closes, its line breaks, and no server is there."""
        self.open()
        self.server.send(8, struct.pack(">H", 4001) + b"bye")
        self.reads("closed 4001 'bye' by the server", "the close of the server")
        self.open()
        self.server.conn.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
        self.server.conn.shutdown(socket.SHUT_RDWR)
        self.reads("closed 1006 '' by the line, not clean", "a broken line")
        self.d.adb("reverse", "--remove", f"tcp:{PORTS['ws']}")
        self.d.tap("Open")
        self.d.wait_texts(lambda t: any(x.startswith("network: ") for x in t), "no server")
        return "4001, 1006 and a failed connect"

    def t_stop(self):
        """A canceled task closes its connection with 1001."""
        self.open()
        self.d.tap("Stop")
        said = self.server.next("Stop")
        if said != (8, struct.pack(">H", 1001)):
            raise Fail(f"the server heard {said}")
        self.d.tap("Text")
        self.reads("closed 1001 '' by this end", "Text after Stop")
        return "the server heard 1001"

    def t_away(self):
        """A message that comes while the app is hidden is there at the return."""
        self.open()
        self.d.key("3")
        time.sleep(2)
        self.server.send(1, b"while away")
        time.sleep(1)
        self.d.launch()
        self.reads("text while away", "the return")
        self.d.tap("Text")
        self.reads("text hello", "Text after the return")
        return "the message of the time away came"

    def t_tls(self):
        """`wss` refuses a certificate that the system does not trust, before the handshake of the WebSocket."""
        self.d.tap("TLS")
        self.d.tap("Open")
        self.d.wait_texts(lambda t: any(x.startswith("network: ") for x in t), "wss with its own certificate")
        said = self.server.next("TLS")
        if said != "gone" or hasattr(self.server, "head"):
            raise Fail(f"the server heard {said}")
        return "refused"


def main():
    if len(sys.argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    d = device.Device(sys.argv[1])
    run = Run(d)
    d.adb("install", "-r", "-t", sys.argv[2], timeout=300)
    failed = 0
    try:
        for name in sys.argv[3:] or ITEMS:
            t0 = time.time()
            try:
                note = run.item(name)
                print(f"[android-socket] {name}: PASS ({note}; {time.time() - t0:.0f} s)", flush=True)
            except (Fail, OSError) as e:
                failed += 1
                print(f"[android-socket] {name}: FAIL ({e})", flush=True)
    finally:
        d.adb("uninstall", device.PKG, check=False)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
