#!/usr/bin/env python3
"""Prints the udid of an iPhone on the oldest or the newest iOS runtime. Usage: xcrun simctl list -j devices available | device.py oldest|newest
The name and the runtime go to stderr. Exit 1: there is no iPhone."""
import json
import re
import sys

found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    m = re.search(r"SimRuntime\.iOS-(\d+)-(\d+)", runtime)
    phones = [d for d in devices if re.match(r"iPhone \d+$", d["name"])] or [d for d in devices if d["name"].startswith("iPhone")]
    if m and phones:
        found.append(((int(m[1]), int(m[2])), phones[0]))
if not found:
    sys.exit("no iPhone simulator")
version, device = (min if sys.argv[1] == "oldest" else max)(found, key=lambda x: x[0])
print(f"{device['name']}, iOS {version[0]}.{version[1]} (runtimes: {', '.join('.'.join(map(str, v)) for v, _ in sorted(found, key=lambda x: x[0]))})", file=sys.stderr)
print(device["udid"])
