#!/usr/bin/env bash
# No source of boink names a Node program or script: a string literal of zig/boink/src that is
# "node", "nodejs", "npm", "npx" or "NODE" (also a command line that starts with one) or that ends
# in ".mjs" fails. Comments do not count. One file may name them: npm.zig starts the package manager that
# `npm` of a Build.roc names. Single lines may name them too (ALLOW): the web specs of `boink test`
# run on the Node of the Playwright driver, and a unit test of devserve.zig writes a serve.mjs.
# Usage: no-node-check.sh [SRC_DIR] (default zig/boink/src).
# The runtime check is tests/boink/no_node/run.sh.
set -eu
src=${1:-$(dirname "$0")/../zig/boink/src}
exec python3 -I - "$src" <<'PY'
import os, re, sys

# (file, line) that may name Node.
ALLOW = {
    # "node" is not a program here.
    ("gen.zig", 'return if (g.fields.len > 0) g.fields[0].name else "node";'),
    # The web specs of `boink test`: Playwright is a Node program. No other command starts it.
    ("specrelease.zig", 'const node = try std.fs.path.join(a, &.{ driver, pins.node_dir, "bin", "node" });'),
    ("spectest.zig", 'node = try std.fs.path.resolveAlloc(a, &.{ d, "..", "..", "..", "node", "bin" });'),
    # A test that the server does not give out serve.mjs.
    ("devserve.zig", 'try f.write("dir/serve.mjs", "server");'),
    ("devserve.zig", 'for ([_][]const u8{ "/__boink/test/serve.mjs", "/__boink/test/dev-client.js", "/__boink/test/", "/__boink/test/../runtime.js" }) |p| try testing.expectEqual(404, (try f.get(p)).status);'),
}
TOKEN = re.compile(r'//.*|\'(?:\\.|[^\'\\])+\'|"((?:\\.|[^"\\])*)"')
BAD = re.compile(r'^(?:NODE|(?:\S*/)?(?:node|nodejs|npm|npx)(?:\.exe|\.cmd)?(?: .*)?)$|\.mjs\b')
# The package managers of `npm` in Build.roc (docs/TEMPLATES_DESIGN.md "Files of npm packages"), and no other file.
ALLOW_FILE = "npm.zig"
src = sys.argv[1]
found, files = [], 0
for top, _, names in os.walk(src):
    for name in sorted(names):
        if not name.endswith(".zig"):
            continue
        files += 1
        path = os.path.join(top, name)
        if os.path.relpath(path, src) == ALLOW_FILE:
            continue
        with open(path, encoding="utf-8") as h:
            for n, line in enumerate(h, 1):
                text = line.strip()
                # A line of a multiline literal is all text.
                values = [text[2:]] if text.startswith("\\\\") else [m[1] for m in TOKEN.finditer(text) if m[1] is not None]
                if any(BAD.search(v) for v in values) and (os.path.relpath(path, src), text) not in ALLOW:
                    found.append(f"{path}:{n}: {text}")
for f in found:
    print("no-node-check: " + f)
if not files:
    print(f"no-node-check: no .zig file in {src}")
print(f"no-node-check: {files} files, {len(found)} literals that name Node")
sys.exit(1 if found or not files else 0)
PY
