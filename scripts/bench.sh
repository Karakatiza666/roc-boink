#!/usr/bin/env bash
# js-framework-benchmark operations on the Joy host and the block host: serve
# reference/joy/build/<opt>/ and build/<opt>/, then run scripts/bench.mjs
# in headless Chromium. Not part of `zig build e2e`; it uses the same ports, so
# do not run both at once. Usage: bench.sh <opt> <joy port> <boink port>
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
opt=$1 joy_port=$2 boink_port=$3
export PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright"

(cd "$root/reference/joy" && exec node www/serve.mjs "$joy_port" "$opt" >/dev/null 2>&1) &
joy=$!
(cd "$root" && exec node platforms/web/www/serve.mjs "$boink_port" "$opt" >/dev/null 2>&1) &
boink=$!
trap 'kill $joy $boink 2>/dev/null || true' EXIT
for url in "http://127.0.0.1:$joy_port/counter/" "http://127.0.0.1:$boink_port/counter/"; do
  for _ in $(seq 100); do
    curl -sf -o /dev/null "$url" && break
    sleep 0.1
  done
  curl -sf -o /dev/null "$url" || { echo "dev server never answered on $url (port in use?)" >&2; exit 1; }
done

node "$root/scripts/bench.mjs" "http://127.0.0.1:$joy_port/jsbench_keyed/" "http://127.0.0.1:$boink_port/jsbench/?nocheck"
