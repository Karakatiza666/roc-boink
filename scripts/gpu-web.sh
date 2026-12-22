#!/usr/bin/env bash
# Spike S0 of docs/design/gpu-worker-design.md (10.1): core GpuDevice and Gpu on the web (gpu.js).
# Builds examples/gpu_l3 (the check flavor) into build/<opt>/gpu_l3.wasm, runs
# tests/e2e/gpu_web.mjs on platforms/web/www in headless Chromium (WebGPU on SwiftShader with
# --enable-unsafe-webgpu), then the mutants below, each on a copy of www/ with one change to
# gpu.js: each must fail the test. zig build gpu-web (after zig build host).
# Usage: gpu-web.sh <roc> <opt>. Work files: .tmp/gpu-web/.
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2
cd "$root" || exit 2
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR" "build/$opt"
pw="$root/tools/playwright/node_modules"
[ -f "$pw/playwright/index.mjs" ] || { echo "gpu-web: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
wasm=build/$opt/gpu_l3.wasm
scripts/roc-build-app.sh "$roc" "$opt" examples/gpu_l3/app.roc "$wasm" || { echo "gpu-web: examples/gpu_l3 did not build" >&2; exit 1; }
run() {
	PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" timeout 200 node tests/e2e/gpu_web.mjs "$1" "$wasm"
}
bad=0
run platforms/web/www || bad=1
# Mutants: name, the text of gpu.js, its replacement.
mutants=(
	'the kernel is not dispatched' 'if (groups > 0) pass.dispatchWorkgroups(groups);' 'if (false) pass.dispatchWorkgroups(groups);'
	'a Task buffer is not freed at the end of its task' 'task.scopes.at(-1)?.conns.push(() => free(id));' 'task.scopes.at(-1)?.conns.push(() => {});'
	'no Unsupported without navigator.gpu' "if (!navigator.gpu) return [3, 'WebGPU: this browser has no navigator.gpu'];" ''
)
work=.tmp/gpu-web
for ((i = 0; i < ${#mutants[@]}; i += 3)); do
	name=${mutants[i]} from=${mutants[i + 1]} to=${mutants[i + 2]}
	dir=$work/mutant-$((i / 3 + 1))
	rm -rf "$dir"
	mkdir -p "$dir"
	cp platforms/web/www/*.js platforms/web/www/index.html "$dir/"
	FROM=$from TO=$to node -e 'const fs = require("fs"); const f = process.argv[1]; const s = fs.readFileSync(f, "utf8"); if (!s.includes(process.env.FROM)) process.exit(1); fs.writeFileSync(f, s.replace(process.env.FROM, process.env.TO));' "$dir/gpu.js" ||
		{ echo "gpu-web: mutant '$name': its text is not in gpu.js" >&2; bad=1; continue; }
	if run "$dir" > "$dir/log" 2>&1; then
		echo "gpu-web: mutant '$name' survived (log $dir/log)" >&2
		bad=1
	else
		echo "gpu-web: mutant '$name' killed: $(grep -m1 '^FAIL' "$dir/log")"
	fi
done
exit $bad
