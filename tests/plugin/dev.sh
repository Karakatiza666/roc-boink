#!/usr/bin/env bash
# `boink dev` with a plugin (PL1 P14, P16): a copy of examples/plugin_tpl under boink dev on
# the web host, with no browser. The log of boink dev tells the level of each change.
#
#   tests/plugin/dev.sh <boink> <roc> <port>     from the repo root, after zig build host boink
#
# | Change                                  | Expected                                        |
# |-----------------------------------------|-------------------------------------------------|
# | prose of Page.up (the button's text)    | level 2: `markup 1 with no build`, no build 2    |
# | code of Page.up (`n + 1` to `n + 2`)    | level 1: build 2                                |
# | the prefix in Build.roc                 | build 3, and a second plugin runner (a new key) |
# | a comment in plugins/upper/Upper.roc    | build 4, and a third plugin runner              |
set -u
boink=$1 roc=$2 port=$3
d=.tmp/dev-plugin
log=.tmp/dev-plugin.log
rm -rf "$d"
mkdir -p .tmp
cp -r examples/plugin_tpl "$d"
rm -rf "$d/.boink"
fail=0
say() { echo "plugin-dev: $*"; }
"$boink" dev --roc="$roc" --port="$port" --max-seconds=200 "$d/app.roc" > "$log" 2>&1 &
pid=$!
trap 'kill "$pid" 2> /dev/null || true' EXIT
# wait_for TEXT SECONDS: the log has TEXT within the time; else the case fails.
wait_for() {
	if timeout "$2" bash -c 'until grep -qF -- "$1" "$2"; do sleep 0.2; done' _ "$1" "$log"; then return 0; fi
	say "no \"$1\" within $2 s"
	sed 's/^/    /' "$log"
	fail=1
	return 1
}
runners() { find "$d/.boink/app/runner" -name runner -type f 2> /dev/null | wc -l; }
if wait_for "build 1 ok" 180; then
	sleep 0.5
	sed -i 's/>Add</>Add one</' "$d/Page.up"
	if wait_for "markup 1 with no build (level 2)" 60; then
		if grep -qF "build 2" "$log"; then say "prose: a build ran"; fail=1; else say "prose ok (level 2)"; fi
	fi
	sed -i 's/n = n + 1/n = n + 2/' "$d/Page.up"
	wait_for "build 2 ok" 120 && say "code ok (level 1)"
	sed -i 's/prefix: "made by upper"/prefix: "made by dev"/' "$d/Build.roc"
	if wait_for "build 3 ok" 120; then
		if [ "$(runners)" = 2 ] && grep -qF '<!-- MADE BY DEV -->' "$d/.boink/app/Page.boink"; then say "Build.roc ok (a new runner)"; else say "Build.roc: $(runners) runners"; fail=1; fi
	fi
	echo '# a change of the plugin' >> "$d/plugins/upper/Upper.roc"
	if wait_for "build 4 ok" 120; then
		if [ "$(runners)" = 3 ]; then say "plugin code ok (a new runner)"; else say "plugin code: $(runners) runners"; fail=1; fi
	fi
fi
kill "$pid" 2> /dev/null
wait "$pid" 2> /dev/null
if [ $fail = 0 ]; then say "all cases passed"; else say "FAILED"; fi
exit $fail
