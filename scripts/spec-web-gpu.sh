#!/usr/bin/env bash
# The shared GPU specs (docs/design/gpu-worker-design.md 9.1, the GPU part: tests/spec/specs/gpu_*.scm
# on tests/spec/gpu.roc; the command lists, atomics and the frame loop: gpu_commands.scm, gpu_atomics.scm,
# gpu_readback.scm on tests/spec/gpu_frame.roc; rendering: gpu_render.scm on tests/spec/gpu_render.roc and
# gpu_cube.scm on tests/spec/gpu_cube.roc; the targets, shapes, writes and formats: gpu_pass.scm on
# tests/spec/gpu_pass.roc; textures that follow a surface: gpu_follow.scm on tests/spec/gpu_follow.roc; the indirect ops: gpu_indirect.scm on
# tests/spec/gpu_indirect.roc; a submit with no read and the sent lists: gpu_send*.scm on tests/spec/gpu.roc) and the mandelbrot readback spec (gpu_mandelbrot.scm, tests/spec/mandelbrot_gpu.roc) on the web runner with WebGPU (SPEC_WEBGPU=1: `--enable-unsafe-webgpu`,
# SwiftShader in the headless shell), against their .verdict goldens (scripts/spec-verdict.sh).
# Then the mutants below, each a change to gpu.js (or game.js, gpu.js and runtime.js) served by a second serve.mjs from a copy of the
# page files: each must fail a spec's golden. zig build spec-web-gpu (after zig build host).
# Last, the spec of examples/mandelbrot (tests/e2e/mandelbrot_web.mjs): on www, on a built site,
# and its mutants, each a copy of the app with one change (zig build boink first).
# Usage: spec-web-gpu.sh <roc> <opt> <port> [part]. Work files: .tmp/spec-web-gpu/ (with a part,
# .tmp/spec-web-gpu-<part>/), .tmp/mandelbrot-*/. Parts (zig build spec-web-gpu-1 to -15):
# 1 the specs and the Mandelbrot app, 2 the gpu.js mutants 1 to 5, 3 the mutants 6 to 10,
# 4 the mutants 11 to 14, 5 to 7 the frame loop and command list mutants 1 to 8, 9 to 16, 17 on,
# 8 the cube spike, the bind group cache and the controls in the browser (tests/e2e/cube_web.mjs,
# binds_web.mjs, controls_web.mjs, ports_web.mjs) and the render mutants 1 to 9,
# 9 the render mutants 10 to 37 and gpu_pass on a device with no optional feature, 10 the mutants of the cube spike, the bind group cache and the controls,
# 11 to 14 the mutants of the Mandelbrot app (app_mutant_here), 15 the render mutants 38 on. Parts share build/$opt, so they
# hold .tmp/spec-web-gpu.lock: one runs at a time.
# No part (zig build spec-web-gpu runs the fifteen parts) runs all of them in one process.
# BLESS=1 writes the goldens from the lines (no mutant).
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 base_port=$3 part=${4:-}
case $part in '' | [1-9] | 1[0-5]) ;; *) echo "spec-web-gpu: no part $part (1 to 15)" >&2; exit 2 ;; esac
cd "$root" || exit 2
# Parts 2 to 15 under BLESS write no goldens: they have nothing to do.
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
specs=(tests/spec/specs/gpu_kinds.scm tests/spec/specs/gpu_textures.scm tests/spec/specs/gpu_owners.scm tests/spec/specs/gpu_surface.scm tests/spec/specs/gpu_mandelbrot.scm tests/spec/specs/gpu_commands.scm tests/spec/specs/gpu_send.scm tests/spec/specs/gpu_send_results.scm tests/spec/specs/gpu_send_clock.scm tests/spec/specs/gpu_send_limit.scm tests/spec/specs/gpu_send_scope.scm tests/spec/specs/gpu_send_place.scm tests/spec/specs/gpu_send_cancel.scm tests/spec/specs/gpu_send_freed.scm tests/spec/specs/gpu_atomics.scm tests/spec/specs/gpu_readback.scm tests/spec/specs/gpu_render.scm tests/spec/specs/gpu_pass.scm tests/spec/specs/gpu_follow.scm tests/spec/specs/gpu_cube.scm tests/spec/specs/gpu_indirect.scm tests/spec/specs/gpu_ids.scm)

# The spec apps and the web runner: the specs and the gpu.js mutants need them (the Mandelbrot app does not).
if [ "${part:-1}" -le 10 ] || [ "$part" = 15 ]; then
scripts/roc-build-app.sh "$roc" "$opt" tests/spec/gpu.roc "build/$opt/gpu.wasm" > "$work/app.log" 2>&1 ||
	{ cat "$work/app.log" >&2; echo "spec-web-gpu: tests/spec/gpu.roc did not build" >&2; exit 1; }
scripts/roc-build-app.sh "$roc" "$opt" tests/spec/gpu_frame.roc "build/$opt/gpu_frame.wasm" > "$work/frame.log" 2>&1 ||
	{ cat "$work/frame.log" >&2; echo "spec-web-gpu: tests/spec/gpu_frame.roc did not build" >&2; exit 1; }
for app in gpu_render gpu_pass gpu_follow gpu_cube gpu_indirect gpu_ids controls host_ports; do
	scripts/roc-build-app.sh "$roc" "$opt" "tests/spec/$app.roc" "build/$opt/$app.wasm" > "$work/$app.log" 2>&1 ||
		{ cat "$work/$app.log" >&2; echo "spec-web-gpu: tests/spec/$app.roc did not build" >&2; exit 1; }
done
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
has_verdict() { grep -q '^\(passed\|failed at\) ' "$1"; }
# run URL OUTDIR SPEC...: one runner call per spec; 0 when every spec equals its golden.
run() {
	local u=$1 out=$2 s name ok=0
	shift 2
	mkdir -p "$out"
	for s in "$@"; do
		name=$(basename "$s" .scm)
		SPEC_WEBGPU=1 JOY_E2E_URL=$u timeout 120 "$work/web.bin" "$s" > "$out/$name.web" 2> "$out/$name.err"
		# A run with no verdict lines (the browser did not start) is a failure, also under BLESS.
		has_verdict "$out/$name.web" || { cat "$out/$name.err" >&2; ok=1; continue; }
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
	'a kind of no host answers 9' gpu_textures "if (k > 131) return [3, " "if (k > 131) return [9, "
	'bytes in a depth format are written' gpu_textures "if (body.length && !px) return [3, " "if (Number.isNaN(px)) return [3, "
	'an R8 storage texture is made' gpu_textures "if (+usage & 2 && !can.includes('s')) return [3, " "if (Number.isNaN(px)) return [3, "
	'2 samples are made' gpu_textures "if (samples > 1 && (samples !== 4 || !can.includes('m'))) return [3, " "if (Number.isNaN(px)) return [3, "
	'mips of R32Float are made' gpu_textures "if (generate && !can.includes('g')) return [3, " "if (Number.isNaN(px)) return [3, "
	'every level goes to level 0' gpu_textures 'texture: obj, mipLevel: i }' 'texture: obj, mipLevel: 0 }'
	'generated mips take the first texel' gpu_textures 'const m = sum / (4 * zs);' 'const m = src[0];'
	'a grid dispatch of one workgroup' gpu_kinds 'pass.dispatchWorkgroups(...groups);' 'pass.dispatchWorkgroups(1);'
	'a kernel reads the other shift' gpu_mandelbrot 'code: source' "code: source.replaceAll(' >> u32(', ' << u32(')"
	'the index of a kernel ignores the grid row' gpu_mandelbrot 'code: source' "code: source.replaceAll('gid.y * (groups.x', '0u * (groups.x')"
	'the device keeps the default buffer limits' gpu_mandelbrot 'requiredLimits: { maxBufferSize, maxStorageBufferBindingSize }' 'requiredLimits: {}'
)
# mutant_www DIR FILE FROM TO: a copy of the page files in DIR with FROM replaced by TO in FILE.
mutant_www() {
	mkdir -p "$1/platforms/web/www"
	cp platforms/web/www/* "$1/platforms/web/www/"
	for d in build tests examples packages; do ln -sfn "$root/$d" "$1/$d"; done
	FROM=$3 TO=$4 node -e 'const fs = require("fs"); const f = process.argv[1]; const s = fs.readFileSync(f, "utf8"); if (!s.includes(process.env.FROM)) process.exit(1); fs.writeFileSync(f, s.replace(process.env.FROM, process.env.TO));' "$1/platforms/web/www/$2"
}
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
	elif ! has_verdict "$m/out/$(basename "$spec" .scm).web"; then
		echo "spec-web-gpu: mutant '$name': the run of $spec has no verdict" >&2
		bad=1
	else
		echo "spec-web-gpu: mutant '$name' killed by $(basename "$spec")"
	fi
	kill $srv 2> /dev/null
	wait $srv 2> /dev/null
done

# The mutants of the frame loop and the command list: name, spec, file of platforms/web/www/,
# its text, its replacement (parts 5 to 7: mutants 1 to 8, 9 to 16, 17 on).
mutants=(
	'windows bind the whole buffer' gpu_commands game.js 'each > 1 ? { buffer: x.obj, offset: off, size } : { buffer: x.obj }' '{ buffer: x.obj }'
	'a window of size 0 is 0 bytes' gpu_commands game.js 'const size = size0 || x.len - off;' 'const size = size0;'
	'no stride check of a window' gpu_commands game.js 'if (bnd.stride > 0 && size % bnd.stride) return bad(' 'if (false) return bad('
	'the usage rule is left to the GPU library' gpu_commands game.js 'if (was && was !== bnd.access) return bad(' 'if (false) return bad('
	'every write goes straight to its buffer' gpu_commands game.js 'e.copyBufferToBuffer(s.up, r.up, r.t.obj, r.off, pad4(r.count));' 'd.queue.writeBuffer(r.t.obj, r.off, b.buffer, b.byteOffset + r.data, pad4(r.count));'
	'the upload offsets are off by 4' gpu_commands game.js 'used ? r.up : r.off' 'used ? r.up + 4 : r.off'
	'the offsets of a copy are swapped' gpu_commands game.js 'e.copyBufferToBuffer(r.src.obj, r.so, r.dst.obj, r.to, r.count)' 'e.copyBufferToBuffer(r.src.obj, r.to, r.dst.obj, r.so, r.count)'
	'a clear clears the whole buffer' gpu_commands game.js 'e.clearBuffer(r.t.obj, r.off, r.count)' 'e.clearBuffer(r.t.obj)'
	'a read copies from offset 0' gpu_commands game.js 'e.copyBufferToBuffer(r.t.obj, r.off, slab.buf, at, size)' 'e.copyBufferToBuffer(r.t.obj, 0, slab.buf, at, size)'
	'an answer has the frame for the stamp' gpu_commands game.js 'r.set([r.length, tag, ...wide(stamp), ...wide(frame), status, n]);' 'r.set([r.length, tag, ...wide(frame), ...wide(stamp), status, n]);'
	'an entry with a stale handle is skipped' gpu_commands game.js "if (!x || !['buffer', 'texture', 'surface'].includes(x.kind)) return bad(" "if (!x) continue; if (false) return bad("
	'the long form length is cut to 16 bits' gpu_commands game.js 'len = w(at + 4);' 'len = w(at + 4) & 0xffff;'
	'the limits give another window alignment' gpu_commands game.js "['storage_offset', 256]" "['storage_offset', 128]"
	'the y and z of a grid are swapped' gpu_commands game.js '[Math.ceil(arg(1) / p.wg), arg(2), arg(3)]' '[Math.ceil(arg(1) / p.wg), arg(3), arg(2)]'
	'a submit with no read does not wait' gpu_send game.js 'd.queue.onSubmittedWorkDone(), stamped]' '0, stamped]'
	'kinds 132 to 138 answer 3' gpu_commands gpu.js 'if (!k || k > 131 && k < 139) return' 'if (!k) return'
	'the workgroups of a dispatch are rounded down' gpu_atomics game.js '[Math.ceil(arg(1) / p.wg), 1, 1]' '[Math.floor(arg(1) / p.wg), 1, 1]'
	'an answer is given twice' gpu_readback game.js 'put(s.arrived.splice(0))' 'put(s.arrived.slice(0))'
	'an answer has the frame after its list' gpu_readback game.js 'for (const job of encode(s, d, env, b, c, frame,' 'for (const job of encode(s, d, env, b, c, frame + 1,'
	'no arrival turn' gpu_readback game.js $'s.jobs.shift().ready);\n    arrive();' 's.jobs.shift().ready);'
	'a render pass in an arrival turn runs' gpu_readback game.js "if (arrival && op === 0x0101) return bad('a render pass in the list of an arrival turn');" ''
	'the reads of a list that did not run are dropped' gpu_readback game.js 'return push({ ready: unrun(b, frame, 9) });' 'return push({ ready: [] });'
	'a Post gets no answer' gpu_readback game.js 'for (const [port, stamp, bytes] of posts) send(port, stamp, frame, bytes);' ''
	'no frame loop' gpu_readback runtime.js "if (!life.dead && x.frame(0)) streams('gpu', 0, x, guarded, apply);" ''
	'ahead is ignored' gpu_send_place send.js '[num - 1]) {' '[99]) {'
	'the lists in flight count for the device' gpu_send_place send.js '(env.task.sent ??= new Map())' '(s.sent ??= new Map())'
	'a canceled send submits' gpu_send_cancel send.js 'if (ac.signal.aborted) return [2];' ''
	'a list is checked before the wait for its place' gpu_send_freed send.js $'  let open;\n  while (!ac.signal.aborted && (open = [...m.values()].filter((x) => !x.ok))[num - 1]) {\n    await Promise.race([open[0].p, new Promise((r) => ac.signal.addEventListener(\'abort\', r, { once: true }))]);\n  }\n  // A canceled task sends nothing (nothing below waits before the submit).\n  if (ac.signal.aborted) return [2];\n  const [answer, x] = submitted(d.features.has(\'timestamp-query\') ? timer(d) : null);\n' $'  let open;\n  const [answer, x] = submitted(d.features.has(\'timestamp-query\') ? timer(d) : null);\n  while (!ac.signal.aborted && (open = [...m.values()].filter((x) => !x.ok))[num - 1]) {\n    await Promise.race([open[0].p, new Promise((r) => ac.signal.addEventListener(\'abort\', r, { once: true }))]);\n  }\n  // A canceled task sends nothing (nothing below waits before the submit).\n  if (ac.signal.aborted) return [2];\n'
	'wait gives the oldest ticket' gpu_send_results send.js 'const x = m.get(num);' 'const x = m.values().next().value;'
	'the error of a sent list is dropped' gpu_send_results game.js 'end(err ? [' 'end(0 ? ['
	'a failed list nobody waited for is silent' gpu_send_scope send.js 'status === 200 || console.error(' 'status === 200 || String('
	'a ticket outlives its scope' gpu_send_scope send.js 'm.forEach((y, id) => y.sc === sc && drop(m, id))' '0'
	'no timestamps are asked for' gpu_send_results gpu.js "['timestamp-query', " '['
	'wait never gives the GPU time' gpu_send_results game.js 'gpuNs > 0 ?' '0 ?'
	'the GPU time has no start' gpu_send_results game.js 'mark?.(e, 0);' ''
	'the clock is told as exact' gpu_send_clock game.js '`${ns}\t0`' '`${ns}\t1`'
	'each list is copied before its replay (perf-010 T7)' gpu_readback game.js 'if (L.d && !L.chain) return replay(L.d, b, frame, arrival);' 'if (false) return replay(L.d, b, frame, arrival);'
)
# game_here K: whether this part runs mutant K of the list above.
game_here() {
	case $part in
	'') return 0 ;;
	5) [ "$1" -le 8 ] ;;
	6) [ "$1" -ge 9 ] && [ "$1" -le 16 ] ;;
	7) [ "$1" -ge 17 ] ;;
	*) return 1 ;;
	esac
}
for ((i = 0; i < ${#mutants[@]}; i += 5)); do
	game_here $((i / 5 + 1)) || continue
	name=${mutants[i]} spec=tests/spec/specs/${mutants[i + 1]}.scm file=${mutants[i + 2]} from=${mutants[i + 3]} to=${mutants[i + 4]}
	m=$work/game-mutant-$((i / 5 + 1))
	mkdir -p "$m/platforms/web/www"
	cp platforms/web/www/* "$m/platforms/web/www/"
	for d in build tests examples packages; do ln -s "$root/$d" "$m/$d"; done
	FROM=$from TO=$to node -e 'const fs = require("fs"); const f = process.argv[1]; const s = fs.readFileSync(f, "utf8"); if (!s.includes(process.env.FROM)) process.exit(1); fs.writeFileSync(f, s.replace(process.env.FROM, process.env.TO));' "$m/platforms/web/www/$file" ||
		{ echo "spec-web-gpu: mutant '$name': its text is not in $file" >&2; bad=1; continue; }
	serve "$m" "$m/serve.log" || { echo "spec-web-gpu: the mutant server did not start" >&2; bad=1; continue; }
	if run "$url" "$m/out" "$spec"; then
		echo "spec-web-gpu: mutant '$name' survived ($spec)" >&2
		bad=1
	elif ! has_verdict "$m/out/$(basename "$spec" .scm).web"; then
		echo "spec-web-gpu: mutant '$name': the run of $spec has no verdict" >&2
		bad=1
	else
		echo "spec-web-gpu: mutant '$name' killed by $(basename "$spec")"
	fi
	kill $srv 2> /dev/null
	wait $srv 2> /dev/null
done

# The mutants of the render kinds and records (parts 8, 9 and 15): name, spec, file, text, replacement.
mutants=(
	'a pipeline with no depth test' gpu_render render.js 'depthCompare: COMPARE[compare]' "depthCompare: 'always'"
	'Keep clears the target' gpu_render render.js "flags & KEEP_COLOUR ? 'load' : 'clear'" "'clear'"
	'the dynamic offsets are dropped' gpu_render render.js 'r.g.make()), r.offsets)' 'r.g.make()), r.offsets.map(() => 0))'
	'an indexed draw of one instance' gpu_render render.js 'draw.drawIndexed(...r.n)' 'draw.drawIndexed(r.n[0])'
	'no scissor' gpu_render render.js 'draw.setScissorRect(...r.n)' 'void 0'
	'no viewport' gpu_render render.js 'draw.setViewport(...r.n)' 'void 0'
	'no blending' gpu_render render.js 'blend: BLEND[mode]' 'blend: undefined'
	'the rows of WriteTexture are read without their padding' gpu_render game.js 'b.subarray(r.data + y * r.bpr, r.data + y * r.bpr + r.row)' 'b.subarray(r.data + y * r.row, r.data + y * r.row + r.row)'
	'WriteTexture writes at the origin' gpu_render game.js 'bytesPerRow: r.pitch }, r.to' 'bytesPerRow: r.pitch }, { ...r.to, origin: [0, 0] }'
	'a depth texture of another size is used' gpu_render render.js 'const other = colour && [' 'const other = false && ['
	'a draw outside a pass is taken' gpu_render render.js 'if (op === 0x0101 ? pass : !pass) return bad(' 'if (op === 0x0101 && pass) return bad('
	'a dispatch inside a pass is taken' gpu_render game.js 'if (pass && op >> 8 === 2) return bad(' 'if (false) return bad('
	'an open pass is taken' gpu_render game.js 'if (pass) return { at: i,' 'if (false) return { at: i,'
	'a bind group takes too few entries' gpu_render render.js 'if (lines.length !== slots.length) return' 'if (lines.length > slots.length) return'
	'a Target surface opens as Storage' gpu_render gpu.js "if (s.t && !t) return [9, 'Target surface'];" ''
	'a Storage surface opens as Target' gpu_render gpu.js 'if (t && !s.t) return' 'if (false) return'
	'a second equal pipeline is made again' gpu_render render.js 'if (have && env.h.has(have[3])) return have;' ''
	'a texture with no Target usage is a target' gpu_render render.js ' || !(t.usage & GPUTextureUsage.RENDER_ATTACHMENT)) return null;' ') return null;'
	'a skipped pass gives no report' gpu_readback game.js 'for (const t of c.reports) report(s, 0x8002, [], t);' ''
	'the Indirect usage is not checked' gpu_indirect game.js 'if (!(t.obj.usage & GPUBufferUsage.INDIRECT))' 'if (false)'
	'the indirect offset is not checked' gpu_indirect game.js 'return off % 4 || off + size > t.len ?' 'return off + size > t.len ?'
	'the end of the indirect arguments is not checked' gpu_indirect game.js 'return off % 4 || off + size > t.len ?' 'return off % 4 ?'
	'an indirect draw takes 3 argument words' gpu_indirect render.js 'op === 0x010b ? 16 : 20' 'op === 0x010b ? 12 : 20'
	'an indexed indirect draw takes 4 argument words' gpu_indirect render.js 'op === 0x010b ? 16 : 20' 'op === 0x010b ? 16 : 16'
	'an indirect dispatch ignores the offset' gpu_indirect game.js 'pass.dispatchWorkgroupsIndirect(r.t.obj, r.off)' 'pass.dispatchWorkgroupsIndirect(r.t.obj, 0)'
	'an indirect draw ignores the offset' gpu_indirect render.js 'draw.drawIndirect(r.t.obj, r.off)' 'draw.drawIndirect(r.t.obj, 0)'
	'an indexed indirect draw ignores the offset' gpu_indirect render.js 'draw.drawIndexedIndirect(r.t.obj, r.off)' 'draw.drawIndexedIndirect(r.t.obj, 0)'
	'a dispatch writes its own argument buffer' gpu_indirect game.js "if (access.get(t) === 'rw') return bad(" 'if (false) return bad('
	'premultiplied colours are blended as straight ones' gpu_pass render.js "Premultiplied: blend('one'" "Premultiplied: blend('src-alpha'"
	'signed vertex numbers are read as unsigned' gpu_pass render.js "I16x2Norm: 'snorm16x2'" "I16x2Norm: 'unorm16x2'"
	'an array slot has a view of one layer' gpu_pass render.js "x.obj.createView({ dimension: '2d-array' })" 'x.obj.createView({ dimension: "2d", arrayLayerCount: 1 })'
	'a compare sampler slot is one of a plain sampler' gpu_pass render.js "{ sampler: { type: 'comparison' } }" '{ sampler: {} }'
	'no depth bias' gpu_pass render.js 'depthBias: +o.bias[0]' 'depthBias: 0'
	'no slope bias' gpu_pass render.js 'depthBiasSlopeScale: +o.bias[1]' 'depthBiasSlopeScale: 0'
	'every pipeline has 1 sample' gpu_pass render.js 'count: +o.samples[0]' 'count: 1'
	'a pipeline with depth only has a fragment stage' gpu_pass render.js 'fragment: o.fragment[0] ?' 'fragment: true ?'
	'a fragment entry with no colour target is left out' gpu_pass render.js 'fragment: o.fragment[0] ?' 'fragment: o.target.length ?'
	'an instance buffer with stride 0 is packed' gpu_pass render.js 'arrayStride: +stride' 'arrayStride: +stride || 4'
	'equal shapes of one batch are two pipelines' gpu_pass render.js 'known.set(key, made);' ''
	'the first bad shape of a batch is not told' gpu_pass render.js 'if (bad >= 0) return' 'if (false) return'
	'a pass resolves nothing' gpu_pass render.js 'resolveTarget: resolve ?' 'resolveTarget: false ?'
	'a pass drops nothing' gpu_pass render.js "flags & drop ? 'discard' : 'store'" "'store'"
	'the depth is dropped with the colour' gpu_pass render.js '[1, 2, 4, 8]' '[1, 2, 4, 12]'
	'the kept depth is cleared' gpu_pass render.js "flags & KEEP_DEPTH ? 'load' : 'clear'" "'clear'"
	'the depth is cleared to 1' gpu_pass render.js 'depthClearValue: r.depthClear' 'depthClearValue: 1'
	'an unknown pass flag is taken' gpu_pass render.js 'if (flags > 15) return' 'if (false) return'
	'a pass with no target is taken' gpu_pass render.js 'if (!colourId && !depthId) return' 'if (false) return'
	'a resolve with no colour is taken' gpu_pass render.js 'if (resolveId && !colourId) return' 'if (false) return'
	'a resolve of 1 sample is taken' gpu_pass render.js 'if (colour.samples === 1 || resolve' 'if (resolve'
	'a resolve into 4 samples is taken' gpu_pass render.js ' || resolve.samples !== 1) return' ') return'
	'a resolve into another format is taken' gpu_pass render.js 'if (colour.format !== resolve.format) return' 'if (false) return'
	'a depth texture of another sample count is taken' gpu_pass render.js 'if (colour && colour.samples !== depth.samples) return' 'if (false) return'
	'a depth texture is taken as the colour' gpu_pass render.js "(!colour || colour.format.startsWith('depth'))" '(!colour)'
	'a pass draws into all levels and layers' gpu_pass render.js "{ dimension: '2d', mipLevelCount: 1, arrayLayerCount: 1 }" '{}'
	'a depth slot reads the stencil too' gpu_pass render.js "{ aspect: 'depth-only' }" '{}'
	'the draws of a list have no times' gpu_pass render.js 'timestampWrites: r.time,' ''
	'a compressed row is one of texels' gpu_pass gpu.js 'bytesPerRow: units(w, i) * px' 'bytesPerRow: lv(w, i) * px'
	'compressed levels are counted in texels' gpu_pass gpu.js 'Math.ceil(lv(n, i) / block)' 'lv(n, i)'
	'no compressed format is asked for' gpu_pass game.js "d.features.has('texture-compression-bc')" 'false'
	'a texture that follows is 0 texels' gpu_pass gpu.js 'Math.max(1, Math.floor(n * scale))' 'Math.floor(n * scale)'
	'a texture that follows ignores its scale' gpu_pass gpu.js 'Math.floor(n * scale)' 'Math.floor(n)'
	'a bind group keeps the old texture after a resize' gpu_pass gpu.js 'g.obj = null' '0'
	'a kernel sees an array of one layer as 2d' gpu_pass gpu.js 'createView({ dimension: x.dim })' 'createView()'
	'a slot sees an array of one layer as 2d' gpu_pass render.js "if (kind === 'Texture2dArray') return" 'if (false) return'
	'a resize leaves the textures that follow' gpu_follow gpu.js $'[s.w, s.h] = [w, hh];\n      fit(s);' '[s.w, s.h] = [w, hh];'
	'a cached bind group keeps the old texture after a resize' gpu_follow gpu.js 'bcache.drop(x.id);' ''
)
render_here() {
	case $part in
	'') return 0 ;;
	8) [ "$1" -le 9 ] ;;
	9) [ "$1" -ge 10 ] && [ "$1" -le 37 ] ;;
	15) [ "$1" -ge 38 ] ;;
	*) return 1 ;;
	esac
}
for ((i = 0; i < ${#mutants[@]}; i += 5)); do
	render_here $((i / 5 + 1)) || continue
	name=${mutants[i]} spec=tests/spec/specs/${mutants[i + 1]}.scm file=${mutants[i + 2]} from=${mutants[i + 3]} to=${mutants[i + 4]}
	m=$work/render-mutant-$((i / 5 + 1))
	mutant_www "$m" "$file" "$from" "$to" || { echo "spec-web-gpu: mutant '$name': its text is not in $file" >&2; bad=1; continue; }
	serve "$m" "$m/serve.log" || { echo "spec-web-gpu: the mutant server did not start" >&2; bad=1; continue; }
	if run "$url" "$m/out" "$spec"; then
		echo "spec-web-gpu: mutant '$name' survived ($spec)" >&2
		bad=1
	elif ! has_verdict "$m/out/$(basename "$spec" .scm).web"; then
		echo "spec-web-gpu: mutant '$name': the run of $spec has no verdict" >&2
		bad=1
	else
		echo "spec-web-gpu: mutant '$name' killed by $(basename "$spec")"
	fi
	kill $srv 2> /dev/null
	wait $srv 2> /dev/null
done

# A device with none of the optional features gives the same lines: the app compares each answer
# with `Render.caps!` (part 9).
if [ -z "$part" ] || [ "$part" = 9 ]; then
	m=$work/no-features
	if mutant_www "$m" gpu.js '.filter((f) => a.features.has(f))' '.filter(() => false)' && serve "$m" "$m/serve.log" &&
		run "$url" "$m/out" tests/spec/specs/gpu_pass.scm; then
		echo "spec-web-gpu: gpu_pass equals its golden on a device with no optional feature"
	else
		cat "$m"/out/*.diff >&2
		echo "spec-web-gpu: gpu_pass fails on a device with no optional feature (lines in $m/out)" >&2
		bad=1
	fi
	kill $srv 2> /dev/null
	wait $srv 2> /dev/null
fi

# The cube spike in the browser: the canvas, the counters and the submits (part 8), and its mutants
# (part 10).
export PW="$root/tools/playwright/node_modules/playwright/index.mjs"
cube() { timeout 250 node tests/e2e/cube_web.mjs "$1" "build/$opt/gpu_cube.wasm" 600; }
if [ -z "$part" ] || [ "$part" = 8 ]; then
	cube platforms/web/www > "$work/cube.log" 2>&1 || bad=1
	cat "$work/cube.log"
fi
mutants=(
	'one submit for the read and the pass' game.js 'const split = first < 0 ? -1 : plan.slice(0, first).findLastIndex((r) => r.op === 0x0208);' 'const split = -1;'
	'the canvas keeps its size after a resize' render.js 'if (x.canvas.width !== x.w || x.canvas.height !== x.h) [x.canvas.width, x.canvas.height] = [x.w, x.h];' ''
	'no depth attachment' render.js 'depthStencilAttachment: depth ?' 'depthStencilAttachment: false ?'
	'the ops of a labeled refresh are not applied' game.js 'if (drew) apply();' ''
)
if [ -z "$part" ] || [ "$part" = 10 ]; then
	for ((i = 0; i < ${#mutants[@]}; i += 4)); do
		name=${mutants[i]} file=${mutants[i + 1]} from=${mutants[i + 2]} to=${mutants[i + 3]}
		m=$work/cube-mutant-$((i / 4 + 1))
		mutant_www "$m" "$file" "$from" "$to" || { echo "spec-web-gpu: mutant '$name': its text is not in $file" >&2; bad=1; continue; }
		if GPU_FAST=1 cube "$m/platforms/web/www" > "$m/log" 2>&1; then
			echo "spec-web-gpu: mutant '$name' survived (log $m/log)" >&2
			bad=1
		elif ! grep -q '^FAIL' "$m/log"; then
			echo "spec-web-gpu: mutant '$name': no check failed, but the test did not end well (log $m/log)" >&2
			bad=1
		else
			echo "spec-web-gpu: mutant '$name' killed: $(grep -m1 '^FAIL' "$m/log")"
		fi
	done
fi

# The bind group cache, the direct writes and the idle loop (part 8), and their mutants (part 10).
binds() { timeout 250 node tests/e2e/binds_web.mjs "$1" "build/$opt/gpu_frame.wasm" "build/$opt/gpu_frame_release.wasm"; }
if [ -z "$part" ] || [ "$part" = 8 ] || [ "$part" = 10 ]; then
	scripts/roc-build-app.sh "$roc" "$opt" tests/spec/gpu_frame.roc "build/$opt/gpu_frame_release.wasm" release > "$work/frame-release.log" 2>&1 ||
		{ cat "$work/frame-release.log" >&2; echo "spec-web-gpu: the release build of tests/spec/gpu_frame.roc failed" >&2; exit 1; }
fi
if [ -z "$part" ] || [ "$part" = 8 ]; then
	binds platforms/web/www > "$work/binds.log" 2>&1 || bad=1
	cat "$work/binds.log"
fi
mutants=(
	'no bind group is cached' gpu.js 'get: (key) => map.get(key),' 'get: () => undefined,'
	'a kept dispatch record survives a free' game.js 'm.epoch === env.cache.epoch &&' 'true &&'
	'the cache has no bound' gpu.js 'if (map.size >= MAX_GROUPS) {' 'if (false) {'
	'a remade surface keeps its view' gpu.js 'x.view = x.drawn = null;' ''
	'a free keeps its bind groups' gpu.js 'bcache.drop(id);' ''
	'every write goes by the upload buffer' game.js 'const used = r.t.sub === sub;' 'const used = true;'
	'a release build keeps the error scopes' game.js 'const scoped = !!x.debug_on;' 'const scoped = true;'
	'an error of the device is not told' game.js 'if (!scoped) env.errors.listeners.push' 'if (false) env.errors.listeners.push'
	'a game asks for any adapter' gpu.js "{ powerPreference: 'high-performance' }" '{}'
	'a direct texture write reads rows without their padding' game.js 'bytesPerRow: r.bpr, rowsPerImage' 'bytesPerRow: r.row, rowsPerImage'
	'a direct texture write goes to the origin' game.js 'd.queue.writeTexture(r.to' 'd.queue.writeTexture({ ...r.to, origin: [0, 0] }'
	'a new size of the canvas leaves an idle loop' gpu.js '?.sized?.(name)' ''
	'an idle loop keeps its animation frames' game.js 'if (!woke) return (L.stopped = true);' 'if (!woke) return requestAnimationFrame(tick);'
)
if [ -z "$part" ] || [ "$part" = 10 ]; then
	for ((i = 0; i < ${#mutants[@]}; i += 4)); do
		name=${mutants[i]} file=${mutants[i + 1]} from=${mutants[i + 2]} to=${mutants[i + 3]}
		m=$work/binds-mutant-$((i / 4 + 1))
		mutant_www "$m" "$file" "$from" "$to" || { echo "spec-web-gpu: mutant '$name': its text is not in $file" >&2; bad=1; continue; }
		if GPU_FAST=1 binds "$m/platforms/web/www" > "$m/log" 2>&1; then
			echo "spec-web-gpu: mutant '$name' survived (log $m/log)" >&2
			bad=1
		elif ! grep -q '^FAIL' "$m/log"; then
			echo "spec-web-gpu: mutant '$name': no check failed, but the test did not end well (log $m/log)" >&2
			bad=1
		else
			echo "spec-web-gpu: mutant '$name' killed: $(grep -m1 '^FAIL' "$m/log")"
		fi
	done
fi

# The facts of core Controls with real keys and a real mouse (part 8), and its mutants of controls.js
# (part 10).
controls() { timeout 120 node tests/e2e/controls_web.mjs "$1" "build/$opt/controls.wasm"; }
if [ -z "$part" ] || [ "$part" = 8 ]; then
	controls platforms/web/www > "$work/controls.log" 2>&1 || bad=1
	cat "$work/controls.log"
fi
mutants=(
	'no press edge of a key' controls.js 'if (!e.repeat) pressed[i >> 5] |= 1 << (i & 31);' ''
	'a repeat of a held key is a press' controls.js 'if (!e.repeat) pressed' 'pressed'
	'a released key stays down' controls.js 'if (i >= 0) down[i >> 5] &= ~(1 << (i & 31));' ''
	'the keys of a text field count' controls.js ' || typing(t)' ''
	'the keys of a composition count' controls.js 'e.isComposing || e.keyCode === 229 || ' ''
	'a lost focus releases nothing' controls.js "on('blur', () => (down.fill(0), release()), false);" ''
	'the press edges are kept' controls.js 'pressed.fill(0);' ''
	'the motion is kept' controls.js 'dx = dy = clicked = 0;' 'clicked = 0;'
	'a press off the surface counts' controls.js '(locked || e.composedPath()[0] === canvas())' 'true'
	'a released button stays held' controls.js 'held &= raw;' ''
	'the place is of the page' controls.js '[width / r.width, height / r.height, r.left, r.top]' '[width / r.width, height / r.height, 0, 0]'
	'the motion under the lock is that of the place' controls.js 'if (locked) (dx' 'if (false) (dx'
	'the surface does not keep the arrows' controls.js '(t === c || document.pointerLockElement)) e.preventDefault();' '(t === c || document.pointerLockElement)) void 0;'
	'the arrows are kept off the surface' controls.js '(t === c || document.pointerLockElement)' 'true'
	'the time of a turn can go back' game.js 'ns = Math.max(ns, L.last);' ''
	'a chord is kept from the browser' controls.js ' && !(e.ctrlKey || e.altKey || e.metaKey)' ''
)
if [ -z "$part" ] || [ "$part" = 10 ]; then
	for ((i = 0; i < ${#mutants[@]}; i += 4)); do
		name=${mutants[i]} file=${mutants[i + 1]} from=${mutants[i + 2]} to=${mutants[i + 3]}
		m=$work/controls-mutant-$((i / 4 + 1))
		mutant_www "$m" "$file" "$from" "$to" || { echo "spec-web-gpu: mutant '$name': its text is not in $file" >&2; bad=1; continue; }
		if GPU_FAST=1 controls "$m/platforms/web/www" > "$m/log" 2>&1; then
			echo "spec-web-gpu: mutant '$name' survived (log $m/log)" >&2
			bad=1
		elif ! grep -q '^FAIL' "$m/log"; then
			echo "spec-web-gpu: mutant '$name': no check failed, but the test did not end well (log $m/log)" >&2
			bad=1
		else
			echo "spec-web-gpu: mutant '$name' killed: $(grep -m1 '^FAIL' "$m/log")"
		fi
	done
fi

# The ports of the host and the input block of a frame loop (part 8), and their mutants (part 10).
ports() { timeout 120 node tests/e2e/ports_web.mjs "$1" "build/$opt/host_ports.wasm"; }
if [ -z "$part" ] || [ "$part" = 8 ]; then
	ports platforms/web/www > "$work/ports.log" 2>&1 || bad=1
	cat "$work/ports.log"
fi
mutants=(
	'a post to a host port with no service is refused' game.js 'if (port >= 0x80000000) return ports.get(port)?.post(bytes);' ''
	'the time of a turn can go back' game.js 'Math.max(ns, L.last)' 'ns'
	'the block is always the long one' game.js 'ports.size ? FIXED_WORDS : BASE_WORDS' 'FIXED_WORDS'
	'the block is always the short one' game.js 'ports.size ? FIXED_WORDS : BASE_WORDS' 'BASE_WORDS'
)
if [ -z "$part" ] || [ "$part" = 10 ]; then
	for ((i = 0; i < ${#mutants[@]}; i += 4)); do
		name=${mutants[i]} file=${mutants[i + 1]} from=${mutants[i + 2]} to=${mutants[i + 3]}
		m=$work/ports-mutant-$((i / 4 + 1))
		mutant_www "$m" "$file" "$from" "$to" || { echo "spec-web-gpu: mutant '$name': its text is not in $file" >&2; bad=1; continue; }
		if GPU_FAST=1 ports "$m/platforms/web/www" > "$m/log" 2>&1; then
			echo "spec-web-gpu: mutant '$name' survived (log $m/log)" >&2
			bad=1
		elif ! grep -q '^FAIL' "$m/log"; then
			echo "spec-web-gpu: mutant '$name': no check failed, but the test did not end well (log $m/log)" >&2
			bad=1
		else
			echo "spec-web-gpu: mutant '$name' killed: $(grep -m1 '^FAIL' "$m/log")"
		fi
	done
fi

# The Mandelbrot app: the page's pixels against the CPU twin of its kernels (part 1), and its mutants (parts 11 to 14).
case $part in [2-9] | 10 | 15) exit $bad ;; esac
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
# A built site: gpu.js, game.js and jobs.js come with it. The headers name released bundles,
# so the copy, with the package mandelbrot in it, names this tree's core, html and web platform.
rm -rf .tmp/mandelbrot-site
cp -r examples/mandelbrot .tmp/mandelbrot-site
rm -rf .tmp/mandelbrot-site/.boink .tmp/mandelbrot-site/dist
cp -r packages/mandelbrot .tmp/mandelbrot-site/mandelbrot
sed -i 's|"\.\./\.\./packages/mandelbrot/|"mandelbrot/|' .tmp/mandelbrot-site/app.roc
sed -i 's|"\.\./\.\./\.\./packages/mandelbrot/|"../mandelbrot/|' .tmp/mandelbrot-site/explorer/main.roc
boink=$root/zig-out/bin/boink
while read -r _ && read -r old && read -r new; do
	for f in .tmp/mandelbrot-site/app.roc .tmp/mandelbrot-site/explorer/main.roc .tmp/mandelbrot-site/mandelbrot/main.roc; do
		sed -i "s|$old|$(realpath --relative-to="$(dirname "$f")" "$new")|" "$f"
	done
done < <(scripts/source-deps.sh examples/mandelbrot/app.roc)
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
	*) [ $((($1 - 1) % 4 + 11)) = "$part" ] ;;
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
	'a busy machine gets no level' explorer/Explorer.roc 'if busy {' 'if busy and between < 10 {' 'finer pixels come during a zoom in on a busy machine'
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
	'the frames show the last level only' explorer/Explorer.roc 'Levels.order_in(Explorer.shown(m), Explorer.screen(m), most).fold' 'Levels.order_in(Explorer.shown(m).take_last(1), Explorer.screen(m), most).fold' 'the canvas shows the old picture moved|the strip it uncovers shows a level'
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
	'a picture that is not finished feeds the levels' explorer/Explorer.roc '(m.whole and Levels.aligned(lattice, l.at))' 'Levels.aligned(lattice, l.at)' '^stopped at the start.* equal the same view drawn from nothing|the app finds no wrong pixel in its pictures'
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
