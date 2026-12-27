#!/usr/bin/env bash
# Browser suite of the Boink platform: serve build/<opt>/
# (and apps/*/www/) with platforms/web/www/serve.mjs, then run
# tests/e2e/run.roc, which runs each tests/e2e/*_test.roc and
# examples/*/tests/*_test.roc in headless Chromium. Usage: e2e-web.sh <roc> <opt> <port> [part]
# A part (1 or 2, tests/e2e/parts.txt) runs only the tests of that part. Without one, all.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3 part=${4:-}
cd "$root"
scripts/free-port.sh --check "$port" 1 || exit 1
# Every run checks the partition, so a new test in no part fails all of them.
scripts/e2e-web-parts.sh check
if [ -n "$part" ]; then
  BOINK_E2E_ONLY=$(scripts/e2e-web-parts.sh list "$part")
  export BOINK_E2E_ONLY
fi
pw="$root/tools/playwright/node_modules/.bin"
if [ ! -x "$pw/playwright" ]; then
  echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2
  exit 1
fi
export PATH="$(dirname "$roc"):$pw:$PATH"
export PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright"
export JOY_E2E_URL="http://127.0.0.1:$port" JOY_OPT="$opt"

cd "$root"
# Each web host flavor defines every hosted function of platforms/web/main.roc (AW2).
for d in "" release/ nosets-release/ dev/; do
  python3 -I scripts/hosted-check.py platforms/web/main.roc "platforms/web/targets/${d}wasm32/host.wasm"
done
# Imports (H0b): each web host object bundles compiler-rt (build.zig), so it imports no
# `__` symbol but the linker's and defines `__multi3`; each app imports only what
# runtime.js's imports() gives (an `i.name === '...'` there).
node -e '
const fs = require("fs");
const linker = new Set(["__linear_memory", "__stack_pointer", "__memory_base", "__table_base", "__indirect_function_table"]);
const given = new Set([...fs.readFileSync("platforms/web/www/runtime.js", "utf8").matchAll(/i\.name === .(\w+)./g)].map((m) => m[1]));
const names = (f) => WebAssembly.Module.imports(new WebAssembly.Module(fs.readFileSync(f))).filter((i) => i.module === "env").map((i) => i.name);
let bad = 0;
const fail = (s) => { console.error("e2e-web imports: " + s); bad++; };
for (const d of ["", "release/", "nosets-release/", "dev/"]) {
  const f = `platforms/web/targets/${d}wasm32/host.wasm`;
  const rt = names(f).filter((n) => n.startsWith("__") && !linker.has(n));
  if (rt.length) fail(`${f} imports ${rt.join(" ")} (compiler-rt not bundled)`);
  if (!fs.readFileSync(f).includes("__multi3")) fail(`${f} has no __multi3 (compiler-rt not bundled)`);
}
const dir = `build/${process.argv[1]}`;
for (const a of fs.readdirSync(dir).filter((a) => a.endsWith(".wasm"))) {
  const miss = names(`${dir}/${a}`).filter((n) => !given.has(n));
  if (miss.length) fail(`${dir}/${a} imports ${miss.join(" ")}, which runtime.js does not give`);
}
process.exit(bad ? 1 : 0);
' "$opt"
# Its stderr stays: a failed bind prints "port N is already in use".
node platforms/web/www/serve.mjs "$port" "$opt" >/dev/null 9>&- &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
# Ready when this server holds the port (ss names its pid) and answers: the port can be taken
# between the check above and the bind, and the tests must never run against that other server.
ours() { ! command -v ss >/dev/null || grep -q "pid=$server," <<<"$(ss -ltnpH "sport = :$port" 2>/dev/null)"; }
for _ in $(seq 100); do
  kill -0 $server 2>/dev/null || { echo "dev server exited (port $port in use?)" >&2; exit 1; }
  ours && curl -sf -o /dev/null "$JOY_E2E_URL/counter_l3/" && break
  sleep 0.1
done
ours || { echo "port $port is held by another process, not this dev server" >&2; exit 1; }
curl -sf -o /dev/null "$JOY_E2E_URL/counter_l3/" || { echo "dev server never answered on $JOY_E2E_URL" >&2; exit 1; }

cd "$root"
# The one-file site of Web.single (RT16c): the routed template as a Path file and a Hash file,
# over HTTP and from file:// (scripts/single-web.sh). With part 1, or with no part.
if [ -z "$part" ] || [ "$part" = 1 ]; then
  scripts/single-web.sh "$roc"
  # The exported pages: hydration, links and Back with static parts (scripts/static-web.sh).
  scripts/static-web.sh "$roc"
  # The static parts of an exported site are right, and not in the wasm (scripts/static-dom.sh).
  scripts/static-dom.sh "$roc"
fi
"$roc" tests/e2e/run.roc
