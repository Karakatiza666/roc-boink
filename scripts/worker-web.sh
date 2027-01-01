#!/usr/bin/env bash
# `core.Worker` on the web (docs/design/gpu-worker-design.md 7, spike S1 of 10.2). Builds
# tests/spec/worker (the check flavor) into build/<opt>/worker.wasm, runs tests/e2e/worker_web.mjs
# on platforms/web/www in headless Chromium, then on the site that `boink build` makes of the app,
# then the mutants below, each on a copy of www/ with one change to jobs.js: each must fail the
# test. Then the services: tests/spec/service into build/<opt>/service.wasm, tests/e2e/service_web.mjs
# (with probe PH0, its times also in .tmp/worker-web/probe.tsv) and its own mutants of jobs.js.
# Then the fork pool: tests/spec/service/app_wide.roc into build/<opt>/service_wide.wasm,
# tests/e2e/fork_web.mjs (pool sizes 1 and 4, shuffle mode, a lane memory bound, a close in a
# fork) and the mutants of jobs.js below. Then the lanes during a fork (F5):
# tests/spec/service_fork/app.roc into build/<opt>/service_fork.wasm, tests/e2e/fork_lanes_web.mjs
# (a job takes a lane mid-fork, its timeout ends the lane) and its mutant.
# zig build worker-web (after zig build host and boink).
# Usage: worker-web.sh <roc> <opt>. Work files: .tmp/worker-web/.
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2
cd "$root" || exit 2
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR" "build/$opt"
pw="$root/tools/playwright/node_modules"
[ -f "$pw/playwright/index.mjs" ] || { echo "worker-web: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
boink=${BOINK:-zig-out/bin/boink}
case $boink in /*) ;; *) boink=$root/$boink ;; esac
work=.tmp/worker-web
rm -rf "$work"
mkdir -p "$work"
wasm=build/$opt/worker.wasm
scripts/roc-build-app.sh "$roc" "$opt" tests/spec/worker/app.roc "$wasm" || { echo "worker-web: tests/spec/worker did not build" >&2; exit 1; }
swasm=build/$opt/service.wasm
scripts/roc-build-app.sh "$roc" "$opt" tests/spec/service/app.roc "$swasm" || { echo "worker-web: tests/spec/service did not build" >&2; exit 1; }
fwasm=build/$opt/service_wide.wasm
scripts/roc-build-app.sh "$roc" "$opt" tests/spec/service/app_wide.roc "$fwasm" || { echo "worker-web: tests/spec/service/app_wide.roc did not build" >&2; exit 1; }
lwasm=build/$opt/service_fork.wasm
scripts/roc-build-app.sh "$roc" "$opt" tests/spec/service_fork/app.roc "$lwasm" || { echo "worker-web: tests/spec/service_fork did not build" >&2; exit 1; }
test=tests/e2e/worker_web.mjs
run() {
	PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" timeout 200 node "$test" "$@"
}
bad=0
run platforms/web/www "$wasm" || bad=1
# The built site. The copy is as deep as tests/spec/worker, so the header paths still hold.
mkdir -p "$work/app"
cp tests/spec/worker/app.roc "$work/app/"
if (cd "$work/app" && timeout 300 "$boink" build --opt="$opt" --roc="$roc" app.roc >../site.log 2>&1); then
	run --site "$work/app/dist" || bad=1
else
	cat "$work/site.log" >&2
	echo "worker-web: boink build made no site" >&2
	bad=1
fi
# Mutants: name, the text of jobs.js, its replacement.
mutants=(
	'the job is never posted' 'w.postMessage({ name: job.name, input: job.input }, [job.input.buffer]);' ''
	'the timeout is not enforced' 'if (job.timeout) job.timer = setTimeout(expire, job.timeout, job);' ''
	'cancel is ignored' 'if (job.result) return;' 'return;'
	'a job outlives its task' 'task?.scopes[0].conns.push(() => (cancel(job), all.delete(id)));' ''
)
# mutate PREFIX WASM: each mutant of `mutants` on its copy of www/ must fail `test` on WASM.
mutate() {
	local i name from to dir
	[ $bad = 0 ] || { echo "worker-web: a test fails with no mutant, so no $1 ran" >&2; return; }
	for ((i = 0; i < ${#mutants[@]}; i += 3)); do
		name=${mutants[i]} from=${mutants[i + 1]} to=${mutants[i + 2]}
		dir=$work/$1-$((i / 3 + 1))
		mkdir -p "$dir"
		cp platforms/web/www/*.js platforms/web/www/index.html "$dir/"
		FROM=$from TO=$to node -e 'const fs = require("fs"); const f = process.argv[1]; const s = fs.readFileSync(f, "utf8"); if (!s.includes(process.env.FROM)) process.exit(1); fs.writeFileSync(f, s.replace(process.env.FROM, process.env.TO));' "$dir/jobs.js" ||
			{ echo "worker-web: mutant '$name': its text is not in jobs.js" >&2; bad=1; continue; }
		if FIRST_FAIL=1 run "$dir" "$2" >"$dir/log" 2>&1; then
			echo "worker-web: mutant '$name' survived (log $dir/log)" >&2
			bad=1
		elif ! grep -q '^FAIL' "$dir/log"; then
			echo "worker-web: mutant '$name': no check failed, but the test did not end well (log $dir/log)" >&2
			bad=1
		else
			echo "worker-web: mutant '$name' killed: $(grep -m1 '^FAIL' "$dir/log")"
		fi
	done
}
mutate mutant "$wasm"
# The services: the test, then its mutants (name, the text of jobs.js, its replacement).
test=tests/e2e/service_web.mjs
PROBE_OUT=$root/$work/probe.tsv run platforms/web/www "$swasm" || bad=1
mkdir -p "$work/service"
cp tests/spec/service/app.roc tests/spec/service/Forks.roc tests/spec/service/Wide.roc "$work/service/"
if (cd "$work/service" && timeout 300 "$boink" build --opt="$opt" --roc="$roc" app.roc >../service-site.log 2>&1); then
	run --site "$work/service/dist" || bad=1
else
	cat "$work/service-site.log" >&2
	echo "worker-web: boink build made no site of tests/spec/service" >&2
	bad=1
fi
mutants=(
	'close does not end the service' 'if (k === 151) return shut(id, [12]), [200];' 'if (k === 151) return [200];'
	'the start bytes are not sent' 'w.postMessage({ service: name, input, shuffle }, [input.buffer]);' 'w.postMessage({ service: name, input: new Uint8Array(), shuffle });'
	'a lost service takes messages' 'shut(port, [12]);
    hub.lost?.(port, why);' 'hub.lost?.(port, why);'
	'the answer is not given' "next?.([200, '', data.bytes]);" "next?.([200, '', new Uint8Array()]);"
)
mutate service-mutant "$swasm"
# The fork pool: tests/spec/service/app_wide.roc, then its mutants.
test=tests/e2e/fork_web.mjs
run platforms/web/www "$fwasm" || bad=1
mutants=(
	'lanes take no chunk' 'while (!l.busy && l.fly.length < 2 && fork.todo.length > 1) {' 'while (false) {'
	'a missing answer is dropped' 'return again([i]);' 'return;'
	'lane results go to the wrong slot' 'x.fork_run(i, 2, ...put(r));' 'x.fork_run(fork.n - 1 - i, 2, ...put(r));'
	'the service worker does not help' 'kicked = false;
    if (!fork) return;' 'kicked = false;
    return;'
)
mutate fork-mutant "$fwasm"
# The lanes during a fork (F5). A lane that ends (`gone`) has no chunk left to run again here:
# the busy rerun moved them when the job came (no mutant of `gone`; the design doc, 17).
test=tests/e2e/fork_lanes_web.mjs
run platforms/web/www "$lwasm" || bad=1
mutants=(
	'chunks behind a job wait for it' 'if (fork) again(busy ? flying(l) : []);' 'if (fork) again([]);'
)
mutate lanes-mutant "$lwasm"
exit $bad
