# Reads the shell, the runtime and the first event of a running `boink dev`: get.py PORT (run.sh).
import http.client, sys

port = int(sys.argv[1])


def get(path):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
    c.request("GET", path)
    r = c.getresponse()
    assert r.status == 200, f"{path}: {r.status}"
    return r


assert b"/__boink/dev.js?build=" in get("/").read()
assert get("/_boink/runtime.js").read()
events = get("/__boink/events")
assert events.readline() == b"event: hello\n"
assert events.readline().startswith(b"data: {")
print("ok")
