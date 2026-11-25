#!/usr/bin/env bash
# H0: generate, build and drive the synthetic apps (see README.md).
# Usage: run.sh <worktree> <port> [shape...]   (shapes: wide1k deep1k wide10k)
# The worktree is a clean checkout (with tools/ linked) where `zig build host boink`
# ran; with probe.patch applied the driver also reads the read path counts.
# Each build runs in the shared lock, in a capped scope; a build that fails or
# hits its cap is logged and that shape stops.
set -u
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
wt=$(cd "$1" && pwd) port=$2
shift 2
if [ $# -eq 0 ]; then shapes=(wide1k deep1k wide10k); else shapes=("$@"); fi
out=$repo/.tmp/h0
mkdir -p "$out" "$repo/.tmp/tmp"
export TMPDIR=$repo/.tmp/tmp
cd "$wt"
python3 "$here/gen.py" "$wt/h0" "$wt" "${shapes[@]}"
pw=$wt/tools/playwright/node_modules
export PLAYWRIGHT_BROWSERS_PATH=$wt/tools/ms-playwright BOINK_PLAYWRIGHT=$pw/playwright/index.mjs
node platforms/web/www/serve.mjs "$port" h0 >/dev/null 2>&1 &
srv=$!
trap 'kill $srv 2>/dev/null' EXIT
cap=(flock "$repo/.tmp/heavy.lock" systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 1500)
for s in "${shapes[@]}"; do
  # Build time and peak memory of the build alone (the lock wait is not in it).
  "${cap[@]}" /usr/bin/time -f "build $s: %e s, %M KB peak" -o "$out/time-$s.txt" \
    scripts/roc-build-app.sh tools/roc/roc speed "h0/$s/app.roc" "build/h0/$s.wasm" >"$out/build-$s.log" 2>&1
  rc=$?
  if [ $rc -ne 0 ]; then
    # 124: the 1,500 s timeout; 137: killed (the memory cap).
    echo "$s: build failed (exit $rc), see $out/build-$s.log"
    continue
  fi
  cat "$out/time-$s.txt"
  echo "$s: wasm $(stat -c %s "build/h0/$s.wasm") B"
  "${cap[@]}" node "$here/drive.mjs" "http://127.0.0.1:$port" "$s" "h0/$s/script.json" >"$out/run-$s.jsonl" 2>&1 || echo "$s: driver failed"
  python3 "$here/analyze.py" "h0/$s/script.json" "$out/run-$s.jsonl" | tee "$out/result-$s.json"
done
