#!/usr/bin/env bash
# Browser suite of the Shpadoinkle platform: serve shpadoinkle/build/<opt>/
# (and apps/*/www/) with shpadoinkle/www/serve.mjs, then run
# shpadoinkle/tests/e2e/run.roc, which runs each tests/e2e/*_test.roc and
# examples/*/tests/*_test.roc in headless Chromium. Usage: e2e-shp.sh <roc> <opt> <port>
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3
pw="$root/tools/playwright/node_modules/.bin"
if [ ! -x "$pw/playwright" ]; then
  echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2
  exit 1
fi
export PATH="$(dirname "$roc"):$pw:$PATH"
export PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright"
export JOY_E2E_URL="http://127.0.0.1:$port" JOY_OPT="$opt"

cd "$root"
node shpadoinkle/www/serve.mjs "$port" "$opt" >/dev/null 2>&1 &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
for _ in $(seq 100); do
  curl -sf -o /dev/null "$JOY_E2E_URL/counter/" && break
  kill -0 $server 2>/dev/null || { echo "dev server exited (port $port in use?)" >&2; exit 1; }
  sleep 0.1
done
curl -sf -o /dev/null "$JOY_E2E_URL/counter/" || { echo "dev server never answered on $JOY_E2E_URL" >&2; exit 1; }

cd "$root/shpadoinkle"
"$roc" tests/e2e/run.roc
