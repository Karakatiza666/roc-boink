# Runs `boink dev` and logs what it tells the pages: a client of its event stream (/__boink/events).
# Each message is one line of MESSAGES, `{"type":"reload",...}`; a `hello` gives the same lines
# for the state it holds (a build or a failure that came before the client). boink's stderr goes
# on to this stderr. Exit: boink's.
# Usage: python3 -I dev_sse.py MESSAGES COMMAND...   (COMMAND runs boink dev, with --port=0)
import http.client, json, re, subprocess, sys, threading

messages, command = sys.argv[1], sys.argv[2:]
open(messages, "w").close()


def log(kind, data):
    with open(messages, "a", encoding="utf-8") as h:
        h.write('{"type":"%s",%s\n' % (kind, data[1:]))


def listen(port):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=600)
    try:
        c.request("GET", "/__boink/events")
        r = c.getresponse()
        kind = ""
        while line := r.readline():
            line = line.decode("utf-8").rstrip("\n")
            if line.startswith("event: "):
                kind = line[7:]
            elif line.startswith("data: ") and kind != "hello":
                log(kind, line[6:])
            elif line.startswith("data: "):
                s = json.loads(line[6:])
                compact = lambda v: json.dumps(v, separators=(",", ":"), ensure_ascii=False)
                if s["build"]:
                    log("reload", compact({"build": s["build"], "nokeep": s["nokeep"]}))
                if s["error"]:
                    log("fail", compact({"text": s["error"]}))
    except (OSError, http.client.HTTPException):
        pass  # the server ends with boink, mid-stream


p = subprocess.Popen(command, stderr=subprocess.PIPE)
client = None
for raw in p.stderr:
    sys.stderr.buffer.write(raw)
    sys.stderr.flush()
    at = re.match(rb"boink dev: http://127\.0\.0\.1:(\d+)/ ", raw)
    if at and client is None:
        client = threading.Thread(target=listen, args=(int(at[1]),), daemon=True)
        client.start()
rc = p.wait()
if client:
    client.join(10)
sys.exit(rc)
