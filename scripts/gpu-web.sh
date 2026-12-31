#!/usr/bin/env bash
# GPU compute on the web (docs/design/gpu-worker-design.md 10.1): core GpuDevice and Gpu on gpu.js.
# Builds examples/gpu_l3 (the check flavor) into build/<opt>/gpu_l3.wasm and runs
# tests/e2e/gpu_web.mjs on platforms/web/www in headless Chromium (WebGPU on SwiftShader with
# --enable-unsafe-webgpu); then builds the same app with `boink build` as a site (dist/) and as
# one file (Web.single) and runs the test on each: a built site gets gpu.js only because the wasm
# calls GpuDevice.open! (zig/boink/src/site.zig). Then the mutants below, each on a copy of www/
# with one change to gpu.js or runtime.js: each must fail the test.
# zig build gpu-web (after zig build host boink).
# Usage: gpu-web.sh <roc> <opt>. Work files: .tmp/gpu-web/, .tmp/gpu-web-site/, .tmp/gpu-web-single/.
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
	PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" timeout 200 node tests/e2e/gpu_web.mjs "$@"
}
bad=0
run www platforms/web/www "$wasm" || bad=1

# The built site and the single file: the app copied two levels below the root (its paths stay
# right), built by boink on the release flavor of the web platform.
boink=zig-out/bin/boink
[ -x "$boink" ] || { echo "gpu-web: no $boink: run zig build boink first" >&2; exit 1; }
file=$("$boink" flavor --pick --platform=web --axes=release) || { echo "gpu-web: boink flavor --pick failed" >&2; exit 1; }
work=.tmp/gpu-web
for kind in site single; do
	app=$work-$kind
	rm -rf "$app"
	mkdir -p "$app"
	cp examples/gpu_l3/app.roc "$app/"
	[ $kind = single ] && printf 'app [build] {\n\tpf: platform "../../platforms/plugin/main.roc",\n\tplugin: "../../packages/plugin/main.roc",\n}\n\nimport plugin.Build\nimport plugin.Web\n\nbuild : Build\nbuild = Build.{ web: Web.single("gpu.html") }\n' > "$app/Build.roc"
	"$boink" build --roc="$roc" $ROC_LOWER --opt=size --no-cache "$app/app.roc" --replace-dep ./platforms/web/main.roc "./platforms/web/$file" > "$app.log" 2>&1
	if [ $kind = site ]; then out=$app/dist; else out=$app/gpu.html; fi
	[ -e "$out" ] || { cat "$app.log" >&2; echo "gpu-web: the $kind did not build" >&2; bad=1; continue; }
	if [ $kind = site ]; then
		ls "$out"/_boink/gpu.*.js > /dev/null 2>&1 || { echo "gpu-web: the site has no _boink/gpu.*.js" >&2; bad=1; }
	fi
	PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" timeout 200 node tests/e2e/gpu_web.mjs "$kind" "$out" || bad=1
done

[ $bad = 0 ] || { echo "gpu-web: a test fails with no mutant, so no mutant ran" >&2; exit 1; }
# Mutants: name, the file of www/, its text, its replacement.
mutants=(
	'the kernel is not dispatched' gpu.js 'if (groups.every((g) => g > 0)) pass.dispatchWorkgroups(...groups);' 'if (false) pass.dispatchWorkgroups(...groups);'
	'a grid dispatch only in its first dimension' gpu.js 'pass.dispatchWorkgroups(...groups);' 'pass.dispatchWorkgroups(groups[0]);'
	'a Task buffer is not freed at the end of its task' gpu.js 'task.scopes.at(-1)?.conns.push(() => free(id));' 'task.scopes.at(-1)?.conns.push(() => {});'
	'no Unsupported without navigator.gpu' gpu.js "if (!navigator.gpu) return [3, 'WebGPU: this browser has no navigator.gpu'];" ''
	'pipelines cached by entry and source only' gpu.js 'const key = `${text}\0${source}`;' 'const key = `${entry}\n${source}`;'
	'a GPU free (kind 127, js_io) frees nothing' runtime.js "return streams['=gpu']?.(k, num)[0] ?? 200;" 'return 200;'
)
for ((i = 0; i < ${#mutants[@]}; i += 4)); do
	name=${mutants[i]} f=${mutants[i + 1]} from=${mutants[i + 2]} to=${mutants[i + 3]}
	dir=$work/mutant-$((i / 4 + 1))
	rm -rf "$dir"
	mkdir -p "$dir"
	cp platforms/web/www/*.js platforms/web/www/index.html "$dir/"
	FROM=$from TO=$to node -e 'const fs = require("fs"); const f = process.argv[1]; const s = fs.readFileSync(f, "utf8"); if (!s.includes(process.env.FROM)) process.exit(1); fs.writeFileSync(f, s.replace(process.env.FROM, process.env.TO));' "$dir/$f" ||
		{ echo "gpu-web: mutant '$name': its text is not in $f" >&2; bad=1; continue; }
	if GPU_FAST=1 run www "$dir" "$wasm" > "$dir/log" 2>&1; then
		echo "gpu-web: mutant '$name' survived (log $dir/log)" >&2
		bad=1
	elif ! grep -q '^FAIL' "$dir/log"; then
		echo "gpu-web: mutant '$name': no check failed, but the test did not end well (log $dir/log)" >&2
		bad=1
	else
		echo "gpu-web: mutant '$name' killed: $(grep -m1 '^FAIL' "$dir/log")"
	fi
done
exit $bad
