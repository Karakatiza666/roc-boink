#!/usr/bin/env bash
# `core.Worker` on the web (docs/design/gpu-worker-design.md 7, spike S1 of 10.2). Builds
# tests/spec/worker (the check flavor) into build/<opt>/worker.wasm, runs tests/e2e/worker_web.mjs
# on platforms/web/www in headless Chromium, then on the site that `boink build` makes of the app,
# then the mutants below, each on a copy of www/ with one change to jobs.js: each must fail the
# test. zig build worker-web (after zig build host and boink).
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
run() {
	PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" timeout 200 node tests/e2e/worker_web.mjs "$@"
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
for ((i = 0; i < ${#mutants[@]}; i += 3)); do
	name=${mutants[i]} from=${mutants[i + 1]} to=${mutants[i + 2]}
	dir=$work/mutant-$((i / 3 + 1))
	mkdir -p "$dir"
	cp platforms/web/www/*.js platforms/web/www/index.html "$dir/"
	FROM=$from TO=$to node -e 'const fs = require("fs"); const f = process.argv[1]; const s = fs.readFileSync(f, "utf8"); if (!s.includes(process.env.FROM)) process.exit(1); fs.writeFileSync(f, s.replace(process.env.FROM, process.env.TO));' "$dir/jobs.js" ||
		{ echo "worker-web: mutant '$name': its text is not in jobs.js" >&2; bad=1; continue; }
	if run "$dir" "$wasm" >"$dir/log" 2>&1; then
		echo "worker-web: mutant '$name' survived (log $dir/log)" >&2
		bad=1
	else
		echo "worker-web: mutant '$name' killed: $(grep -m1 '^FAIL' "$dir/log")"
	fi
done
exit $bad
