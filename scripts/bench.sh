#!/usr/bin/env bash
# js-framework-benchmark operations on the block host: serve build/<opt>/, then run
# scripts/bench.mjs in headless Chromium. Not part of `zig build e2e-web`; it uses the
# same port, so do not run both at once. Usage: bench.sh <opt> <port>
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
opt=$1 port=$2
export PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright"

(cd "$root" && exec node platforms/web/www/serve.mjs "$port" "$opt" >/dev/null 2>&1 9>&-) &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
url="http://127.0.0.1:$port/counter_l3/"
for _ in $(seq 100); do
  curl -sf -o /dev/null "$url" && break
  sleep 0.1
done
curl -sf -o /dev/null "$url" || { echo "dev server never answered on $url (port in use?)" >&2; exit 1; }

node "$root/scripts/bench.mjs" "http://127.0.0.1:$port/jsbench_l3/?nocheck"
