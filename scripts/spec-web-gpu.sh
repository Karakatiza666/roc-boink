#!/usr/bin/env bash
# The shared GPU specs (docs/design/gpu-worker-design.md 9.1, the GPU part: tests/spec/specs/gpu_*.scm
# on tests/spec/gpu.roc) and the mandelbrot readback spec (gpu_mandelbrot.scm, tests/spec/mandelbrot_gpu.roc) on the web runner with WebGPU (SPEC_WEBGPU=1: `--enable-unsafe-webgpu`,
# SwiftShader in the headless shell), against their .verdict goldens (scripts/spec-verdict.sh).
# Then the mutants below, each a change to gpu.js served by a second serve.mjs from a copy of the
# page files: each must fail a spec's golden. zig build spec-web-gpu (after zig build host).
# Last, the spec of examples/mandelbrot (tests/e2e/mandelbrot_web.mjs): on www, on a built site,
# and its mutants, each a copy of the app with one change (zig build boink first).
# Usage: spec-web-gpu.sh <roc> <opt> <port> [part]. Work files: .tmp/spec-web-gpu/ (with a part,
# .tmp/spec-web-gpu-<part>/), .tmp/mandelbrot-*/. Parts, each under 300 s (zig build
# spec-web-gpu-1 to -8): 1 the specs and the Mandelbrot app, 2 the gpu.js mutants 1 to 5,
# 3 the mutants 6 to 10, 4 the mutants 11 to 14, 5 to 8 the mutants of the Mandelbrot app
# (app_mutant_here). No part runs all of them; no part runs
# twice. Parts share build/$opt, so they hold .tmp/spec-web-gpu.lock: one runs at a time.
# No part (zig build spec-web-gpu runs the eight parts) runs all of them in one process.
# BLESS=1 writes the goldens from the lines (no mutant).
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 base_port=$3 part=${4:-}
case $part in '' | [1-8]) ;; *) echo "spec-web-gpu: no part $part (1 to 8)" >&2; exit 2 ;; esac
cd "$root" || exit 2
# Parts 2 to 8 under BLESS write no goldens: they have nothing to do.
[ -n "${BLESS:-}" ] && [ -n "$part" ] && [ "$part" != 1 ] && exit 0
export TMPDIR=$root/.tmp/tmp
work=$root/.tmp/spec-web-gpu${part:+-$part}
rm -rf "$work"
mkdir -p "$TMPDIR" "$work" "build/$opt"
exec 9> "$root/.tmp/spec-web-gpu.lock"
flock 9
pw="$root/tools/playwright/node_modules/.bin"
[ -x "$pw/playwright" ] || { echo "spec-web-gpu: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
export PATH="$pw:$PATH" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright"
specs=(tests/spec/specs/gpu_kinds.scm tests/spec/specs/gpu_textures.scm tests/spec/specs/gpu_owners.scm tests/spec/specs/gpu_surface.scm tests/spec/specs/gpu_mandelbrot.scm)

# The spec apps and the web runner: the specs and the gpu.js mutants need them (the Mandelbrot app does not).
if [ "${part:-1}" -le 4 ]; then
scripts/roc-build-app.sh "$roc" "$opt" tests/spec/gpu.roc "build/$opt/gpu.wasm" > "$work/app.log" 2>&1 ||
	{ cat "$work/app.log" >&2; echo "spec-web-gpu: tests/spec/gpu.roc did not build" >&2; exit 1; }
scripts/roc-build-app.sh "$roc" "$opt" tests/spec/mandelbrot_gpu.roc "build/$opt/mandelbrot_gpu.wasm" > "$work/mandelbrot.log" 2>&1 ||
	{ cat "$work/mandelbrot.log" >&2; echo "spec-web-gpu: tests/spec/mandelbrot_gpu.roc did not build" >&2; exit 1; }
# roc exits 2 on a warning (roc-playwright 0.15.1 has one), so the binary decides.
"$roc" build $ROC_LOWER --output="$work/web.bin" tests/spec/web.roc > "$work/web.build" 2>&1
[ -x "$work/web.bin" ] || { cat "$work/web.build" >&2; echo "spec-web-gpu: the web runner did not build" >&2; exit 1; }
fi

# serve DIR LOG: serve.mjs in DIR on a free port from base_port; sets srv and url.
serve() {
	local p
	p=$(scripts/free-port.sh 1 "$base_port") || return 1
	(cd "$1" && exec node "$root/platforms/web/www/serve.mjs" "$p" "$opt") > "$2" 2>&1 &
	srv=$!
	url=http://127.0.0.1:$p
	for _ in $(seq 100); do
		curl -sf -o /dev/null "$url/gpu/" && return 0
		sleep 0.1
	done
	return 1
}
# run URL OUTDIR SPEC...: one runner call per spec; 0 when every spec equals its golden.
run() {
	local u=$1 out=$2 s name ok=0
	shift 2
	mkdir -p "$out"
	for s in "$@"; do
		name=$(basename "$s" .scm)
		SPEC_WEBGPU=1 JOY_E2E_URL=$u timeout 120 "$work/web.bin" "$s" > "$out/$name.web" 2> "$out/$name.err"
		# A run with no verdict lines (the browser did not start) is a failure, also under BLESS.
		grep -q '^\(passed\|failed at\) ' "$out/$name.web" || { cat "$out/$name.err" >&2; ok=1; continue; }
		scripts/spec-verdict.sh web "$s" "$out/$name.web" 2> "$out/$name.diff" || ok=1
	done
	return $ok
}

bad=0
if [ -z "$part" ] || [ "$part" = 1 ]; then
serve "$root" "$work/serve.log" || { echo "spec-web-gpu: serve.mjs did not start" >&2; exit 1; }
trap 'kill $srv 2> /dev/null' EXIT
if run "$url" "$work/out" "${specs[@]}"; then
	echo "spec-web-gpu: ${#specs[@]} specs equal their goldens"
else
	cat "$work"/out/*.diff >&2
	echo "spec-web-gpu: a spec differs from its golden (lines in $work/out)" >&2
	bad=1
fi
kill $srv 2> /dev/null
wait $srv 2> /dev/null
[ -n "${BLESS:-}" ] && exit $bad
fi

# Mutants: name, spec, the text of gpu.js, its replacement.
mutants=(
	'a grid dispatch only in its first dimension' gpu_kinds 'pass.dispatchWorkgroups(...groups);' 'pass.dispatchWorkgroups(groups[0]);'
	'a Task buffer is not freed at the end of its task' gpu_owners 'task.scopes.at(-1)?.conns.push(() => free(id));' 'task.scopes.at(-1)?.conns.push(() => {});'
	'a free keeps the handle' gpu_kinds '    h.delete(id);' ''
	'a stage 2 kind answers 9' gpu_kinds "if (k > 131) return [3, " "if (k > 131) return [9, "
	'bytes in a depth format are written' gpu_textures "if (body.length && !px) return [3, " "if (Number.isNaN(px)) return [3, "
	'an R8 storage texture is made' gpu_textures "if (+usage & 2 && !can.includes('s')) return [3, " "if (Number.isNaN(px)) return [3, "
	'2 samples are made' gpu_textures "if (samples > 1 && (samples !== 4 || !can.includes('m'))) return [3, " "if (Number.isNaN(px)) return [3, "
	'mips of R32Float are made' gpu_textures "if (generate && !can.includes('g')) return [3, " "if (Number.isNaN(px)) return [3, "
	'every level goes to level 0' gpu_textures 'texture: obj, mipLevel: i }' 'texture: obj, mipLevel: 0 }'
	'generated mips take the first texel' gpu_textures 'const m = sum / (4 * zs);' 'const m = src[0];'
	'a grid dispatch of one workgroup' gpu_mandelbrot 'pass.dispatchWorkgroups(...groups);' 'pass.dispatchWorkgroups(1);'
	'a kernel reads the other shift' gpu_mandelbrot 'code: source' "code: source.replaceAll(' >> u32(', ' << u32(')"
	'the index of a kernel ignores the grid row' gpu_mandelbrot 'code: source' "code: source.replaceAll('gid.y * (groups.x', '0u * (groups.x')"
	'the device keeps the default buffer limits' gpu_mandelbrot 'requiredLimits: { maxBufferSize, maxStorageBufferBindingSize }' 'requiredLimits: {}'
)
# mutant_here K: whether this part runs gpu.js mutant K (1 to 14): 1 to 5, 6 to 10, 11 to 14.
mutant_here() {
	case $part in
	'') return 0 ;;
	2) [ "$1" -le 5 ] ;;
	3) [ "$1" -ge 6 ] && [ "$1" -le 10 ] ;;
	4) [ "$1" -ge 11 ] ;;
	*) return 1 ;;
	esac
}
for ((i = 0; i < ${#mutants[@]}; i += 4)); do
	mutant_here $((i / 4 + 1)) || continue
	name=${mutants[i]} spec=tests/spec/specs/${mutants[i + 1]}.scm from=${mutants[i + 2]} to=${mutants[i + 3]}
	m=$work/mutant-$((i / 4 + 1))
	mkdir -p "$m/platforms/web/www"
	cp platforms/web/www/* "$m/platforms/web/www/"
	for d in build tests examples packages; do ln -s "$root/$d" "$m/$d"; done
	FROM=$from TO=$to node -e 'const fs = require("fs"); const f = process.argv[1]; const s = fs.readFileSync(f, "utf8"); if (!s.includes(process.env.FROM)) process.exit(1); fs.writeFileSync(f, s.replace(process.env.FROM, process.env.TO));' "$m/platforms/web/www/gpu.js" ||
		{ echo "spec-web-gpu: mutant '$name': its text is not in gpu.js" >&2; bad=1; continue; }
	serve "$m" "$m/serve.log" || { echo "spec-web-gpu: the mutant server did not start" >&2; bad=1; continue; }
	if run "$url" "$m/out" "$spec"; then
		echo "spec-web-gpu: mutant '$name' survived ($spec)" >&2
		bad=1
	else
		echo "spec-web-gpu: mutant '$name' killed by $(basename "$spec")"
	fi
	kill $srv 2> /dev/null
	wait $srv 2> /dev/null
done

# The Mandelbrot app: the page's pixels against the CPU twin of its kernels (part 1), and its mutants (parts 5 to 8).
case $part in 2 | 3 | 4) exit $bad ;; esac
# The Blitz app (tests/blitz/mandelbrot) has a copy of the page, byte for byte.
cmp examples/mandelbrot/Mandelbrot.boink examples/blitz/mandelbrot/Mandelbrot.boink || bad=1
export PW="$root/tools/playwright/node_modules/playwright/index.mjs"
"$roc" build $ROC_LOWER --opt=speed --output="$work/twin" tests/mandelbrot/twin.roc > "$work/twin.build" 2>&1
[ -x "$work/twin" ] || { cat "$work/twin.build" >&2; echo "spec-web-gpu: tests/mandelbrot/twin.roc did not build" >&2; exit 1; }
mandelbrot() { timeout 400 node tests/e2e/mandelbrot_web.mjs "$@" "$work/twin"; }
if [ -z "$part" ] || [ "$part" = 1 ]; then
scripts/roc-build-app.sh "$roc" "$opt" examples/mandelbrot/app.roc "build/$opt/mandelbrot.wasm" > "$work/explorer.log" 2>&1 ||
	{ cat "$work/explorer.log" >&2; echo "spec-web-gpu: examples/mandelbrot did not build" >&2; exit 1; }
mandelbrot www platforms/web/www "build/$opt/mandelbrot.wasm" || bad=1
# A built site, on the released bundles that the header names (www above is on this tree): gpu.js and jobs.js come with it. The copy is as deep as the app.
rm -rf .tmp/mandelbrot-site
cp -r examples/mandelbrot .tmp/mandelbrot-site
rm -rf .tmp/mandelbrot-site/.boink .tmp/mandelbrot-site/dist
boink=$root/zig-out/bin/boink
if (cd .tmp/mandelbrot-site && timeout 300 "$boink" build --opt="$opt" --roc="$roc" app.roc) > "$work/site.log" 2>&1; then
	mandelbrot site .tmp/mandelbrot-site/dist || bad=1
else
	cat "$work/site.log" >&2
	echo "spec-web-gpu: boink build made no Mandelbrot site" >&2
	bad=1
fi
fi
[ "$part" = 1 ] && exit $bad
# app_mutant_here K: whether this part runs mutant K of the app.
app_mutant_here() {
	case $part in
	'') return 0 ;;
	*) [ $((($1 - 1) % 4 + 5)) = "$part" ] ;;
	esac
}
# Mutants: name, the file of the app, its text, its replacement, and the checks of mandelbrot_web.mjs
# that it is aimed at (a regular expression on their text). Only the failure of one of these kills it.
mutants=(
	'a new view does not cancel the old render' Mandelbrot.boink 'view = Camera.home
			glide = 0
			fling = Camera.still
			moves = moves + 1
			ctx.latest!("render", Explorer.render!)' 'view = Camera.home
			glide = 0
			fling = Camera.still
			moves = moves + 1
			ctx.run!(Explorer.render!)' 'the old buffers are freed at once|no pass of the old view comes after'
	'the orbit is not reused' explorer/Explorer.roc 'Some(r) if Camera.fits(' 'Some(r) if Bool.False and Camera.fits(' 'a pan reuses the orbit'
	'a reused orbit ignores where the view is' explorer/Explorer.roc 'Camera.grid_offset(Camera.offset(anchor, view, pixel), width, height)' '{ x: -0.5, y: 0.5 }' '^pan with the orbit.* equal the same view drawn from nothing'
	'a drag renders before it ends' Mandelbrot.boink 'ctx.cancel!("render")' 'ctx.latest!("render", Explorer.render!)' 'no pass runs before the drag ends'
	'a stopped render starts again' explorer/Explorer.roc 'Render.move!(gpu, from, seen, level, next, spare)' 'Render.move!(gpu, { ..from, anchor: { im: from.anchor.re, re: from.anchor.im } }, seen, level, next, spare)' 'after a drag there and back every pixel goes on'
	'a drag draws no level' explorer/Explorer.roc 'if busy {' 'if busy and m.drag == Idle {' 'the strip it uncovers shows a level|a tile of a level is on its way'
	'a busy machine gets no level' explorer/Explorer.roc 'if busy {' 'if busy and Explorer.quiet($paint) {' 'finer pixels come during a zoom in on a busy machine'
	'a zoom in draws nothing until it ends' explorer/Explorer.roc 'if busy {' 'if busy and m.glide >= 0 {' 'finer pixels come during a zoom in on a busy machine'
	'a frame waits for the levels' explorer/Explorer.roc 'gpu.frame!(surface).map_err(gpu_error)?' 'while busy and io.read!(|n| n.filled == m.filled and n.planned != n.moves) and io.now!() - time < 4000 {
				io.write!(|n| { ..n, ticket: n.ticket + 1 })
				io.sleep!(10)?
			}
			gpu.frame!(surface).map_err(gpu_error)?' 'the frames of a drag do not wait for the levels'
	'a click ends the render' Mandelbrot.boink 'drawn = moves + 1' 'drawn = moves' 'the render goes on after a click'
	'a release has no inertia' Mandelbrot.boink 'fling = next' 'fling = Camera.still' 'the view goes on after the release'
	'a press does not stop the inertia' Mandelbrot.boink 'fling = Camera.still
			trail = [' 'trail = [' 'a press stops the inertia'
	'the frames show the last level only' explorer/Explorer.roc 'Levels.order(Explorer.shown(m), Explorer.screen(m)).fold' 'Levels.order(Explorer.shown(m).take_last(1), Explorer.screen(m)).fold' 'the canvas shows the old picture moved|the strip it uncovers shows a level'
	'a glide ends between the pixels of the levels' explorer/Explorer.roc 'if (step.left == 0) Explorer.landed(m, view) else view' 'view' 'the glide ends on the pixels of the old view'
	'the plain switch changes nothing' explorer/Explorer.roc 'if (m.plain) Plain else Full' 'if (m.plain) Full else Full' 'the plain picture is another one'
	'the plain picture gets more samples' explorer/Explorer.roc 'if look == Full {' 'if look != Full or look != Plain {' 'the plain picture has one sample'
	'the picture at rest has one sample' explorer/Explorer.roc 'if look == Full {' 'if look == Full and io.read!(|now| now.moves) > 1000000 {' 'the picture gets more samples'
	'a wheel turn does not stop the samples' Mandelbrot.boink 'fling = Camera.still
			ctx.cancel!("render")
			ctx.first!("live"' 'fling = Camera.still
			ctx.first!("live"' 'the turn frees the buffers of the samples|no sample is shown after the turn began'
	'the samples stop at the limit of the depth' explorer/Explorer.roc 'Sampler.run!(gpu, target, picture, use.sources' 'Sampler.run!(gpu, target, { ..picture, view: { ..picture.view, limit: Camera.limit(picture.view.scale) } }, use.sources' '^open, samples.* equal the same view drawn from nothing'
	'the picture is a 64th of a pixel off' explorer/Explorer.roc '		offset: Camera.grid_offset(Camera.offset(anchor, view, pixel), width, height)' '		offset: (|at| { x: at.x + 0.015625, y: at.y })(Camera.grid_offset(Camera.offset(anchor, view, pixel), width, height))' ' equal the CPU twin| equal the same view drawn from nothing'
	'a tile shows only when it is whole' explorer/Explorer.roc 'Some(t) if Levels.finest_there(' 'Some(t) if Bool.False and Levels.finest_there(' 'a frame shows what is finished of a tile that is being drawn'
	'the picture at rest is not checked' explorer/Explorer.roc 'if Check.skips(picture, bytes) => {' 'if Check.skips(picture, bytes) and io.read!(|now| now.moves) > 1000000 => {' 'the check of the deep view finds the table sound'
)
for ((i = 0; i < ${#mutants[@]}; i += 5)); do
	app_mutant_here $((i / 5 + 1)) || continue
	name=${mutants[i]} f=${mutants[i + 1]} from=${mutants[i + 2]} to=${mutants[i + 3]} aim=${mutants[i + 4]}
	dir=.tmp/mandelbrot-mutant-$((i / 5 + 1))
	rm -rf "$dir"
	cp -r examples/mandelbrot "$dir"
	rm -rf "$dir/.boink" "$dir/dist"
	FROM=$from TO=$to node -e 'const fs = require("fs"); const f = process.argv[1]; const s = fs.readFileSync(f, "utf8"); if (!s.includes(process.env.FROM)) process.exit(1); fs.writeFileSync(f, s.replaceAll(process.env.FROM, process.env.TO));' "$dir/$f" ||
		{ echo "spec-web-gpu: mutant '$name': its text is not in $f" >&2; bad=1; continue; }
	scripts/roc-build-app.sh "$roc" "$opt" "$dir/app.roc" "$dir/app.wasm" > "$dir/build.log" 2>&1 ||
		{ cat "$dir/build.log" >&2; echo "spec-web-gpu: mutant '$name' did not build" >&2; bad=1; continue; }
	since=$SECONDS
	MUTANT_AIM=$aim mandelbrot www platforms/web/www "$dir/app.wasm" > "$dir/log" 2>&1
	code=$?
	took=$((SECONDS - since))
	# The checks that failed and say nothing of this mutant.
	others=$(grep -c '^FAIL' "$dir/log")
	case $code in
	3) echo "spec-web-gpu: mutant '$name' killed after $took s ($((others - 1)) other checks failed): $(grep '^FAIL' "$dir/log" | tail -n 1)" ;;
	0) echo "spec-web-gpu: mutant '$name' survived after $took s: no check aimed at it failed, $others others did (log $dir/log)" >&2; bad=1 ;;
	*) echo "spec-web-gpu: mutant '$name' not killed: its run ended with exit $code after $took s (log $dir/log)" >&2; tail -n 5 "$dir/log" >&2; bad=1 ;;
	esac
done
exit $bad
