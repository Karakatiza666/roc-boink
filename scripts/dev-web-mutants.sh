#!/usr/bin/env bash
# The revert checks of the site that `boink dev` serves (RT16d), run by scripts/dev-web.sh on the
# routed copy it left in .tmp/dev-web-routed/ (its build, .boink/*/web/, holds the site boink wrote):
# a copy of platforms/web/www with one rule of dev.mjs reverted is started in place of dev.mjs on
# that build, and tests/e2e/dev_site.mjs must fail. The copy's other files are links.
#   1. base      the base path is always `/` (the redirect of `/`, the paths under `/docs`)
#   2. fallback  a path with no file is no route of the page (the history fallback)
#   3. subdir    a file of a www/ subdirectory is not served
# Usage: dev-web-mutants.sh <port>   (run from the repo root, after dev-web.sh's sessions; <port> is free)
# Exit 1 when a mutant is not killed or does not apply.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 2
port=$1
rt=.tmp/dev-web-routed
pw="$root/tools/playwright/node_modules"
out=$(ls -d "$root/$rt"/.boink/*/web 2>/dev/null | head -1)
[ -n "$out" ] && [ -f "$out/site/base" ] || { echo "dev-web-mutants: no site in $rt/.boink/*/web (run dev-web.sh first)" >&2; exit 1; }
bad=0
mutant() { # name old new
	local name=$1 old=$2 new=$3 m=$root/.tmp/dev-web-mutant-$1 f pid log rc
	rm -rf "$m"
	mkdir -p "$m"
	for f in platforms/web/www/*; do ln -s "$root/$f" "$m/$(basename "$f")"; done
	rm "$m/dev.mjs"
	python3 -I - "$root/platforms/web/www/dev.mjs" "$m/dev.mjs" "$old" "$new" <<'PY' || { echo "FAIL $name: the mutant does not apply (dev.mjs changed)"; bad=1; return; }
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src).read()
assert s.count(old) == 1, "mutant text not found once: " + old
open(dst, "w").write(s.replace(old, new))
PY
	log=$m/dev.log
	# dev.mjs ends when its stdin ends (boink stopped): a pipe that stays open for the check.
	local hold spid
	exec {hold}< <(sleep 130)
	spid=$!
	node "$m/dev.mjs" "$port" "$root/$rt/www" "$out" >"$log" 2>&1 <&"$hold" &
	pid=$!
	up=0
	for _ in $(seq 100); do
		(echo > "/dev/tcp/127.0.0.1/$port") 2>/dev/null && { up=1; break; }
		sleep 0.1
	done
	if [ $up = 0 ]; then
		echo "FAIL mutant $name: the server did not start ($(head -c 200 "$log"))"
		bad=1
		kill "$pid" "$spid" 2>/dev/null
		exec {hold}<&-
		return
	fi
	PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
		timeout 120 node tests/e2e/dev_site.mjs "http://127.0.0.1:$port" --no-browser >"$m/site.out" 2>&1
	rc=$?
	kill "$pid" "$spid" 2>/dev/null
	wait "$pid" 2>/dev/null
	exec {hold}<&-
	if [ $rc = 0 ]; then
		echo "FAIL mutant $name: dev_site.mjs passed"
		bad=1
	elif killed=$(grep -m1 '^FAIL' "$m/site.out"); then
		echo "PASS mutant $name killed: $killed"
	else
		echo "FAIL mutant $name: dev_site.mjs failed without a failed check (exit $rc; $(head -c 200 "$m/site.out"))"
		bad=1
	fi
}
mutant base ".then((t) => t.trim() || '/', () => '/')" ".then(() => '/', () => '/')"
mutant fallback "if (req.method === 'GET' && !path.extname(rest)) {" "if (false) {"
mutant subdir "parts.some((p) => p === ''" "parts.some((p) => parts.length > 1 || p === ''"
exit $bad
