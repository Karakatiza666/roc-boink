"""TLS echo server for test/wire.sh (local only).

usage: echo_server.py <1.2|1.3> <cert> <key> <portfile> [tls1.2 ciphers]
Binds 127.0.0.1 on a free port, writes it to <portfile>, echoes every connection, and
exits by itself after 120 s so it can never linger.
"""
import os, socket, ssl, sys, threading

ver, cert, key, portfile = sys.argv[1:5]
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(cert, key)
v = ssl.TLSVersion.TLSv1_3 if ver == "1.3" else ssl.TLSVersion.TLSv1_2
ctx.minimum_version = v
ctx.maximum_version = v
if len(sys.argv) > 5:
    ctx.set_ciphers(sys.argv[5])
threading.Timer(120, lambda: os._exit(0)).start()
srv = socket.create_server(("127.0.0.1", 0))
with open(portfile + ".tmp", "w") as f:
    f.write(str(srv.getsockname()[1]))
os.rename(portfile + ".tmp", portfile)


def serve(c):
    try:
        with ctx.wrap_socket(c, server_side=True) as s:
            print("[server]", s.version(), s.cipher()[0], flush=True)
            while True:
                d = s.recv(65536)
                if not d:
                    break
                s.sendall(d)
    except Exception as e:
        print("[server] error:", e, flush=True)


while True:
    c, _ = srv.accept()
    threading.Thread(target=serve, args=(c,), daemon=True).start()
