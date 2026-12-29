#!/usr/bin/env bash
# The record of sizes and times (docs/BOINK_BENCHMARKS.md 3 and 4, steps BM0 and BM1).
#
#   scripts/perf-record.sh sizes [--update] [--hosts]
#
# sizes: builds the release wasm of the apps below and measures runtime.js, then checks
# each against perf/sizes.tsv (lines `<key>\t<bytes>\t<budget>`, after a `# key: value`
# header of the conditions: commit, date, machine, flavor, tools).
#   web/size/<app>.wasm    release flavor (a template app runs its `ops`), --opt=size:
#                          counter_l3, jsbench_l3, todomvc_l3, stress_l3, api_l3, form, shared_l3, outer, widgets_l3
#                          (the CONSOLIDATE gate word "sizes"), jsbench, todomvc, and contacts
#                          (a lazy each, WN3)
#   web/speed/jsbench.wasm   the same at --opt=speed (the jfb entry)
#   web/size/tree.wasm, web/size/tree.wasm.br   examples/tree, a component that uses itself
#                          (docs/STATEFUL_RECURSION_DESIGN.md 12): the wasm and its Brotli 11
#   web/size/parts.wasm   release, --opt=size, recorded only (budget "-", in NOBUDGET):
#                          the components app (BOINK_TASK_WRITES "AW6.3a result")
#   web/size/slots_nested.wasm   the same: content in component parents, forwarded, with
#                          a component use in it (JF7, the cost of children)
#   web/runtime.js.raw, web/runtime.js.br   raw, and Brotli quality 11 (Node's zlib), of the
#                          runtime.js a release ships: without its comments
#                          (scripts/strip-js-comments.mjs, SJ1)
#   web/router.js.raw, web/router.js.br   the same of router.js, the router's add-on (RT4)
#   web/stream.js.raw, web/stream.js.br   the same of stream.js, the add-on of HTTP transfers (F10)
#   web/locks.js.raw, web/locks.js.br     the same of locks.js, the add-on of `Io.exclusive!` (ST10)
#   web/gpu.js.raw, web/gpu.js.br         the same of gpu.js, the add-on of core GpuDevice and Gpu (GPU1)
#   web/game.js.raw, web/game.js.br       the same of game.js, the add-on of the frame loop and the GPU command list
#   web/send.js.raw, web/send.js.br       the same of send.js, the add-on of `Gpu.send!`
#   web/render.js.raw, web/render.js.br   the same of render.js, the add-on of core Render
#   web/controls.js.raw, web/controls.js.br  the same of controls.js, the add-on of core Controls
#   web/{devices,assets,pictures,packs,blocks,text,audio,saves}.js.raw and .br  the same of the add-ons of core Facts,
#            Asset, TextRaster, Audio and Saves. assets.js, pictures.js, packs.js and blocks.js are recorded
#            only (budget "-")
#   web/audio.{mixer,decode}.wasm.raw and .br  the wasm files of audio.js, which `zig build host` makes, and
#   web/packs.{decode,heights}.wasm.raw and .br  those of packs.js (budget "-")
#   web/js.js.raw, web/js.js.br              the same of js.js, which starts the components of `.js` files
#   web/pointer.js.raw, web/pointer.js.br the same of pointer.js, the pointer add-on (EV2)
#   tool/boink.x86_64-linux  the x86_64 Linux boink of a release, stripped: the build of
#                          scripts/release-tools.sh (-Dcpu=baseline -Dstrip -Dversion)
#   blitz/libhost-<profile>.a, dvui/*    host and app bytes, recorded only (budget "-"):
#                          only --hosts measures them (scripts/package-blitz.sh sizes reads
#                          the last cargo build of the Blitz host and does not build it)
#   dvui/{headless,window}/libhost.a     the x86_64 Linux hosts (zig build dvui-release -Ddvui);
#   dvui/TARGET/{headless,window}/libhost.a   the same for arm64glibc, x64mingw and arm64mac
#                          (arm64mac headless only: the window host needs a Mac)
#   dvui/counter, dvui/todos   the examples/dvui apps (.boink) built by boink --opt=speed on
#                          a staged x64glibc window platform (release path B), stripped
# The check (exit 1 on a FAIL):
#   size > budget                       FAIL "over budget"; --update refuses to write it.
#                                       Raise the budget by hand in a commit that says why.
#   size != recorded, size <= budget    pass, with a line that asks for --update
#   a key with no line, a line with no key   FAIL
# --update writes perf/sizes.tsv: the new sizes, the kept budgets, and for a new key the
# budget recorded + 1 %, rounded up to 64 B (BOINK_BENCHMARKS Q2), or "-" for a key in
# NOBUDGET. Host lines and their
# header line are kept unless --hosts measured them.
#
# Run from anywhere; it works in the repo it lives in. It runs `zig build host boink` first
# (the hosts, the platform flavors and boink). Every build is its own capped job
# (PERF_MEM, default 16G, no swap; PERF_TIMEOUT seconds per build, default and at most 600),
# one at a time. So do not run the script itself in one scope with a time limit: the whole
# run takes longer than one job may. Work files: .tmp/perf/ (TMPDIR=.tmp/tmp). ROC: the compiler (default tools/roc/roc).
# jfb (the js-framework-benchmark run, BOINK_BENCHMARKS 6) is scripts/jfb.sh. The other kinds
# of BOINK_BENCHMARKS (web, blitz, dvui) come with BM2 and BM5.
. "$(dirname "$0")/roc-env.sh"
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
export TMPDIR=$ROOT/.tmp/tmp
mkdir -p "$TMPDIR"
ROC=${ROC:-tools/roc/roc}
case $ROC in /*) ;; *) ROC=$ROOT/$ROC ;; esac
ZIG=$ROOT/tools/zig/zig
MEM=${PERF_MEM:-16G}
TMO=${PERF_TIMEOUT:-600}
[ "$TMO" -le 600 ] 2>/dev/null || TMO=600 # the machine rule: no job runs longer than 600 s
RECORD=$ROOT/perf/sizes.tsv
WORK=$ROOT/.tmp/perf

kind=${1:-}
[ $# -gt 0 ] && shift
UPDATE=0
HOSTS=0
for a in "$@"; do
	case $a in
	--update) UPDATE=1 ;;
	--hosts) HOSTS=1 ;;
	*) echo "perf-record.sh: unknown argument $a" >&2; exit 2 ;;
	esac
done
case $kind in
sizes) ;;
jfb) echo "perf-record.sh jfb: use scripts/jfb.sh (fetch, build, check, bench, table)" >&2; exit 2 ;;
web | blitz | dvui) echo "perf-record.sh $kind: not made yet (docs/BOINK_BENCHMARKS.md 10, BM2 to BM5)" >&2; exit 2 ;;
*) sed -n '2,/^set -u/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2 ;;
esac

# With JOB_TIER (heavy or medium; scripts/ci.sh passes it on), each build runs through
# scripts/job.sh in a slot of that tier and its memory cap (PERF_MEM is then ignored).
cap() {
	if [ -n "${JOB_TIER:-}" ]; then
		"$ROOT/scripts/job.sh" "$JOB_TIER" --timeout "$TMO" -- "$@"
	else
		systemd-run --user --scope --quiet -p MemoryMax="$MEM" -p MemorySwapMax=0 timeout "$TMO" "$@"
	fi
}

# key  opt  source  (all release flavor; the platform runs a template app's `ops`)
APPS="web/size/counter_l3.wasm size examples/counter_l3/app.roc
web/size/jsbench_l3.wasm size examples/jsbench_l3/app.roc
web/size/todomvc_l3.wasm size examples/todomvc_l3/app.roc
web/size/stress_l3.wasm size examples/stress_l3/app.roc
web/size/api_l3.wasm size examples/api_l3/app.roc
web/size/form.wasm size examples/form/app.roc
web/size/storage_l3.wasm size examples/storage_l3/app.roc
web/size/shared_l3.wasm size examples/shared_l3/app.roc
web/size/outer.wasm size examples/outer/app.roc
web/size/widgets_l3.wasm size examples/widgets_l3/app.roc
web/size/jsbench.wasm size examples/jsbench/app.roc
web/size/todomvc.wasm size examples/todomvc/app.roc
web/size/contacts.wasm size examples/contacts/app.roc
web/size/routes.wasm size examples/routes/app.roc
web/speed/jsbench.wasm speed examples/jsbench/app.roc
web/size/parts.wasm size examples/parts/app.roc
web/size/slots_nested.wasm size examples/slots_nested/app.roc
web/size/render_value.wasm size examples/render_value/app.roc
web/size/tree.wasm size examples/tree/app.roc"
# Keys recorded with no budget ("-"): a new line of one gets "-", not recorded + 1 %.
NOBUDGET="web/size/parts.wasm web/size/slots_nested.wasm web/size/render_value.wasm web/assets.js.raw web/assets.js.br web/pictures.js.raw web/pictures.js.br web/packs.js.raw web/packs.js.br web/blocks.js.raw web/blocks.js.br web/packs.decode.wasm.raw web/packs.decode.wasm.br web/packs.heights.wasm.raw web/packs.heights.wasm.br"

t0=$(date +%s)
rm -rf "$WORK"
mkdir -p "$WORK/wasm"
MEASURED=$WORK/measured.tsv # key bytes
: > "$MEASURED"
fails=0

echo "[perf] zig build host boink"
if ! cap "$ZIG" build -Droc="$ROC" host boink > "$WORK/zig-build.log" 2>&1; then
	tail -n 20 "$WORK/zig-build.log" >&2
	echo "[perf] FAIL zig build host boink (log .tmp/perf/zig-build.log)" >&2
	exit 1
fi
export BOINK=$ROOT/zig-out/bin/boink

# Brotli quality 11 size of a file.
br11() {
	node -e 'const z=require("zlib"),fs=require("fs");const b=fs.readFileSync(process.argv[1]);process.stdout.write(String(z.brotliCompressSync(b,{params:{[z.constants.BROTLI_PARAM_QUALITY]:11,[z.constants.BROTLI_PARAM_SIZE_HINT]:b.length}}).length))' "$1"
}

while read -r key opt src; do
	out=$WORK/wasm/$(echo "$key" | tr / _)
	s=$(date +%s)
	if cap scripts/roc-build-app.sh "$ROC" "$opt" "$src" "$out" release > "$WORK/build.log" 2>&1 && [ -f "$out" ]; then
		bytes=$(stat -c %s "$out")
		printf '%s\t%s\n' "$key" "$bytes" >> "$MEASURED"
		echo "[perf] $key $bytes B ($(($(date +%s) - s)) s)"
		if [ "$key" = web/size/tree.wasm ]; then
			printf '%s\t%s\n' "$key.br" "$(br11 "$out")" >> "$MEASURED"
		fi
	else
		tail -n 20 "$WORK/build.log" >&2
		echo "[perf] FAIL $key: the build of $src failed (exit or cap; MemoryMax=$MEM, timeout ${TMO}s)" >&2
		fails=$((fails + 1))
	fi
done <<< "$APPS"

# The runtime.js and the add-ons a release ships: without their comments and indentation (SJ1, scripts/strip-js-comments.mjs).
for js in runtime.js router.js stream.js pointer.js locks.js gpu.js game.js send.js render.js controls.js devices.js assets.js pictures.js packs.js blocks.js text.js audio.js saves.js js.js; do
	rt=$WORK/$js
	if ! node scripts/strip-js-comments.mjs "platforms/web/www/$js" "$rt"; then
		echo "[perf] FAIL $js: the comments were not stripped" >&2
		exit 1
	fi
	printf '%s\t%s\n' "web/$js.raw" "$(stat -c %s "$rt")" >> "$MEASURED"
	br=$(br11 "$rt")
	printf '%s\t%s\n' "web/$js.br" "$br" >> "$MEASURED"
	echo "[perf] $js $(stat -c %s "$rt") B raw, $br B Brotli 11"
done
for w in audio.mixer.wasm audio.decode.wasm packs.decode.wasm packs.heights.wasm; do
	f=platforms/web/www/$w
	bytes=$(stat -c %s "$f") && br=$(br11 "$f") || exit 1
	printf '%s\t%s\n' "web/$w.raw" "$bytes" "web/$w.br" "$br" >> "$MEASURED"
	echo "[perf] $w $bytes B raw, $br B Brotli 11"
done

# The boink of a release for x86_64 Linux: the flags of scripts/release-tools.sh tools_build_one.
if cap "$ZIG" build --build-file zig/boink/build.zig -Dversion="$(scripts/zon-version.sh)" -Dtarget=x86_64-linux -Dcpu=baseline -Dstrip --prefix "$WORK/tool" > "$WORK/tool.log" 2>&1; then
	bytes=$(stat -c %s "$WORK/tool/bin/boink")
	printf '%s\t%s\n' tool/boink.x86_64-linux "$bytes" >> "$MEASURED"
	echo "[perf] tool/boink.x86_64-linux $bytes B"
else
	tail -n 20 "$WORK/tool.log" >&2
	echo "[perf] FAIL tool/boink.x86_64-linux: boink did not build" >&2
	fails=$((fails + 1))
fi

# The DVUI hosts of each target and the two apps (see the header).
dvui_hosts() {
	local key opts out w=$WORK/dvui a
	while read key opts out; do # no -r: "\ " is a space in opts
		# shellcheck disable=SC2086
		if ! cap "$ZIG" build -Droc="$ROC" dvui-release $opts > "$WORK/dvui-release.log" 2>&1; then
			echo "[perf] note: zig build dvui-release $opts failed (log .tmp/perf/dvui-release.log); $key not measured" >&2
			continue
		fi
		printf '%s\t%s\n' "${key}headless/libhost.a" "$(stat -c %s "zig-out/$out/headless/libhost.a")" >> "$MEASURED"
		case $opts in
		*-Ddvui\ * | -Ddvui) printf '%s\t%s\n' "${key}window/libhost.a" "$(stat -c %s "zig-out/$out/window/libhost.a")" >> "$MEASURED" ;;
		esac
	done <<-'EOF'
		dvui/ -Ddvui dvui-release
		dvui/arm64glibc/ -Ddvui\ -Ddvui-target=aarch64-linux-gnu dvui-release/aarch64-linux
		dvui/x64mingw/ -Ddvui\ -Ddvui-target=x86_64-windows-gnu dvui-release/x86_64-windows
		dvui/arm64mac/ -Ddvui-target=aarch64-macos dvui-release/aarch64-macos
	EOF
	# The apps: x86_64 window hosts again (the builds above left them in zig-out/dvui-release/).
	rm -rf "$w"
	if ! cap scripts/package-dvui.sh platform "$w/platforms/dvui" window ../../../../../packages/core/main.roc x64glibc > "$WORK/dvui-apps.log" 2>&1; then
		echo "[perf] note: the DVUI platform was not staged (log .tmp/perf/dvui-apps.log); dvui/counter and dvui/todos not measured" >&2
		return
	fi
	for a in counter todos; do
		mkdir -p "$w/app/$a"
		cp examples/dvui/$a/*.roc examples/dvui/$a/*.boink "$w/app/$a/"
		# boink reads the vocabulary from the platform path: the stage is named platforms/dvui.
		sed -i -e 's|"../../../platforms/dvui/main.roc"|"../../platforms/dvui/main.roc"|' -e 's|"../../../packages/|"../../../../../packages/|' "$w/app/$a/app.roc"
		if (cd "$w/app/$a" && cap "$BOINK" build --roc="$ROC" --opt=speed --output="$w/$a" app.roc) > "$WORK/dvui-apps.log" 2>&1 && [ -f "$w/$a" ]; then
			strip -o "$w/$a.stripped" "$w/$a"
			printf '%s\t%s\n' "dvui/$a" "$(stat -c %s "$w/$a.stripped")" >> "$MEASURED"
		else
			echo "[perf] note: boink build of examples/dvui/$a failed (log .tmp/perf/dvui-apps.log)" >&2
		fi
	done
}

# Host bytes (recorded only).
HOSTS_LINE=""
if [ $HOSTS -eq 1 ]; then
	dvui_hosts
	if cap scripts/package-blitz.sh sizes > "$WORK/blitz-sizes.log" 2>&1; then
		sed -n 's/^libhost.a (\([a-z]*\), debug info stripped): \([0-9]*\) bytes$/blitz\/libhost-\1.a\t\2/p' "$WORK/blitz-sizes.log" >> "$MEASURED"
	fi
	grep -q '^blitz/' "$MEASURED" || echo "[perf] note: no Blitz libhost.a (build it first: scripts/package-blitz.sh sdk or scripts/blitz.sh); not measured" >&2
	HOSTS_LINE="# hosts: measured with --hosts at the commit above; blitz from the last cargo build in .tmp/blitz/target (stripped of debug info), DVUI by zig build dvui-release"
fi

# ---------------------------------------------------------------- check against the record
recorded() { [ -f "$RECORD" ] && awk -F'\t' -v k="$1" '!/^#/ && $1 == k { print $2 "\t" $3; exit }' "$RECORD"; }
stale=0
over=0
if [ ! -f "$RECORD" ]; then
	echo "[perf] no perf/sizes.tsv yet"
	[ $UPDATE -eq 1 ] || fails=$((fails + 1))
fi
while IFS=$'\t' read -r key bytes; do
	line=$(recorded "$key")
	if [ -z "$line" ]; then
		if [ $UPDATE -eq 1 ]; then
			echo "[perf] $key: a new line ($bytes B)"
		else
			[ -f "$RECORD" ] && echo "[perf] FAIL $key: no line in perf/sizes.tsv"
			fails=$((fails + 1))
		fi
		continue
	fi
	rec=${line%%$'\t'*}
	bud=${line#*$'\t'}
	if [ "$bud" != - ] && [ "$bytes" -gt "$bud" ]; then
		echo "[perf] FAIL $key: $bytes B is over its budget $bud B (recorded $rec B, $((bytes - rec)) B more). Make it smaller, or raise the budget by hand in a commit that says why"
		over=$((over + 1))
	elif [ "$bytes" != "$rec" ]; then
		echo "[perf] $key: $bytes B, recorded $rec B ($((bytes - rec)) B), budget $bud B"
		stale=$((stale + 1))
	fi
done < "$MEASURED"
# A line with no key: a key that the script no longer measures (host lines only with --hosts).
if [ -f "$RECORD" ]; then
	while IFS=$'\t' read -r key _; do
		case $key in blitz/* | dvui/*) [ $HOSTS -eq 1 ] || continue ;; bundle/*) continue ;; esac
		if ! awk -F'\t' -v k="$key" '$1 == k { f = 1 } END { exit !f }' "$MEASURED"; then
			if [ $UPDATE -eq 1 ]; then
				echo "[perf] $key: no longer measured; its line goes"
			else
				echo "[perf] FAIL $key: a line in perf/sizes.tsv, but no such key is measured (or its build failed)"
				fails=$((fails + 1))
			fi
		fi
	done < <(grep -v '^#' "$RECORD")
fi
fails=$((fails + over))

# ---------------------------------------------------------------- update
if [ $UPDATE -eq 1 ]; then
	if [ $over -ne 0 ] || [ $fails -ne 0 ]; then
		echo "[perf] --update refused: $over size(s) over budget, $((fails - over)) other failure(s); perf/sizes.tsv not changed"
		exit 1
	fi
	commit=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
	[ -n "$(git status --porcelain 2>/dev/null)" ] && commit="$commit dirty"
	cpu=$(lscpu | sed -n 's/^Model name: *//p' | head -1)
	ram=$(awk '/^MemTotal/ { printf "%.0f GiB", $2 / 1048576 }' /proc/meminfo)
	gov=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo unknown)
	load=$(cut -d' ' -f1-3 /proc/loadavg)
	new=$WORK/sizes.tsv
	{
		echo "# perf/sizes.tsv: release sizes in bytes, made by scripts/perf-record.sh sizes --update (docs/BOINK_BENCHMARKS.md 3, 4). Do not edit by hand, except a budget: raise it in a commit that says why"
		echo "# columns: key, bytes, budget (\"-\": recorded, not gated)"
		# A `# note:` line of the record (a size the user accepted, and why) stays.
		[ -f "$RECORD" ] && grep '^# note:' "$RECORD"
		echo "# commit: $commit"
		echo "# date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
		echo "# machine: $cpu, $(nproc) threads, $ram, kernel $(uname -r), governor $gov, load $load"
		echo "# browser: - (no browser: sizes only)"
		echo "# driver: -"
		echo "# flavor: web/size: release (a template app gives \`ops\` in its \`main\`), --opt=size; web/speed: the same, --opt=speed; scripts/roc-build-app.sh with $ROC_LOWER --target=wasm32 --wasm-stack-size=1048576; runtime.js: the release one, comments stripped (scripts/strip-js-comments.mjs); runtime.js.br: Brotli quality 11, Node zlib"
		echo "# tools: roc $(tr -d '\n' < .roc-version), zig $("$ZIG" version), node $(node --version), boink $(scripts/zon-version.sh)"
		if [ -n "$HOSTS_LINE" ]; then echo "$HOSTS_LINE"; elif [ -f "$RECORD" ]; then grep '^# hosts:' "$RECORD"; fi
		while IFS=$'\t' read -r key bytes; do
			line=$(recorded "$key")
			case $key in
			blitz/* | dvui/*) bud=- ;;
			*)
				if [ -n "$line" ]; then
					bud=${line#*$'\t'}
				elif [[ " $NOBUDGET " == *" $key "* ]]; then
					bud=-
				else
					bud=$(((bytes * 101 + 99) / 100))
					bud=$(((bud + 63) / 64 * 64))
				fi
				;;
			esac
			printf '%s\t%s\t%s\n' "$key" "$bytes" "$bud"
		done < "$MEASURED"
		# Host lines not measured this time are kept, and the bundle lines (recorded by hand).
		[ $HOSTS -eq 1 ] || { [ -f "$RECORD" ] && grep -E '^(blitz|dvui)/' "$RECORD"; }
		[ -f "$RECORD" ] && grep -E '^bundle/' "$RECORD"
	} > "$new"
	mkdir -p "$(dirname "$RECORD")"
	mv "$new" "$RECORD"
	echo "[perf] perf/sizes.tsv written ($(grep -vc '^#' "$RECORD") lines, $(($(date +%s) - t0)) s)"
	exit 0
fi

echo "[perf] $(wc -l < "$MEASURED") sizes in $(($(date +%s) - t0)) s"
if [ $fails -ne 0 ]; then
	echo "[perf] FAIL: $over over budget, $((fails - over)) other failure(s)"
	exit 1
fi
if [ $stale -ne 0 ]; then
	echo "[perf] pass: no size over its budget. $stale size(s) differ from the record: update it with scripts/perf-record.sh sizes --update and say why in the commit"
else
	echo "[perf] pass: every size equals the record"
fi
exit 0
