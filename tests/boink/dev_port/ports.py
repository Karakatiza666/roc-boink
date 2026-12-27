# The port checks of run.sh.
# Usage: python3 -I ports.py BOINK ROC APPDIR
import re, socket, subprocess, sys, threading, urllib.request

boink, roc, app = sys.argv[1:]
fails = []


def hold(port):
    """A listener on 127.0.0.1:port, or None when another process has the port (busy too)."""
    s = socket.socket()
    try:
        s.bind(("127.0.0.1", port))
    except OSError:
        s.close()
        return None
    s.listen()
    return s


def dev(*flags):
    p = subprocess.Popen([boink, "dev", "--roc=" + roc, *flags], cwd=app, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, errors="replace")
    limit = threading.Timer(120, p.kill)
    limit.start()
    return p, limit


# The default port is busy: a later one serves.
held = hold(8788)
p, limit = dev("--max-seconds=3")
log, port, status = [], None, None
for line in p.stderr:
    log.append(line)
    m = re.match(r"boink dev: (http://127\.0\.0\.1:(\d+)/) ", line)
    if m and port is None:
        port = int(m[2])
        try:
            status = urllib.request.build_opener(urllib.request.ProxyHandler({})).open(m[1], timeout=10).status
        except OSError as e:
            status = e
code = p.wait()
limit.cancel()
if held:
    held.close()
if port is None or not 8788 < port <= 8807 or status != 200 or code != 0 or f"boink dev: port 8788 is in use: serving on {port}\n" not in log:
    fails.append(f"busy default port: exit {code}, port {port}, status {status}\n{''.join(log)[-3000:]}")

# The port of --port is busy: an error, and no other port.
held = socket.socket()
held.bind(("127.0.0.1", 0))
held.listen()
taken = held.getsockname()[1]
p, limit = dev(f"--port={taken}", "--max-seconds=1")
text = p.stderr.read()
code = p.wait()
limit.cancel()
held.close()
if code != 1 or text != f"boink dev: using app.roc of the working directory\nboink dev: port {taken} is already in use\n":
    fails.append(f"busy --port: exit {code}\n{text[-3000:]}")

for f in fails:
    print("FAIL dev_port:", f)
sys.exit(1 if fails else 0)
