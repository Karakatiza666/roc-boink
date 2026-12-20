"""Reads `simctl list -j devices available` and prints the id of one iPhone on the oldest or newest iOS runtime."""
import json
import re
import sys

found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    version = re.search(r"iOS-([\d-]+)$", runtime)
    for d in devices:
        if version and re.fullmatch(r"iPhone \d+e?", d["name"]):
            found.append(([int(n) for n in version[1].split("-")], len(d["name"]), d["name"], d["udid"]))
if not found:
    sys.exit("no iPhone")
edge = (min if sys.argv[1] == "oldest" else max)(f[0] for f in found)
best = min(f[1:] for f in found if f[0] == edge)
print("device", edge, best[1], file=sys.stderr)
print(best[2])
