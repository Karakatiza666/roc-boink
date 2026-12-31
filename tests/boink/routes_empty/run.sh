#!/usr/bin/env bash
# A `routes/` with no route file is no route tree (RT3, routes.zig readDisk): git keeps the
# empty src/routes/ of `boink new` with a `.gitkeep`.
# 1. A web app builds the same site and the same copy in .boink/, byte for byte, with such a
#    routes/ and with none.
# 2. An app that imports `Routes` with no route file gets an error that says to add one.
# 3. `boink dev` of that app: the first route file starts a build of a routed app.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
case $boink in /*) ;; *) boink=$PWD/$boink ;; esac
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
rm -rf "$work"
mkdir -p "$work/plain"
work=$(cd "$work" && pwd)
fail=0
bad() { echo "FAIL routes_empty: $*"; fail=1; }

# The apps are two directories below $work, with the app file in src/.
rel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$work/a/b/src")
printf 'roc-boink-web %s\nroc-boink-core %s\nroc-boink-html %s\n' "$rel/platforms/web/main.roc" "$rel/packages/core/main.roc" "$rel/packages/html/main.roc" >"$work/urls.txt"

with=$work/plain/with without=$work/plain/without
timeout 20 "$boink" new "$with" --urls="$work/urls.txt" >/dev/null || bad "boink new"
# The counter beside app.roc: this test is about routes/ only.
mv "$with/src/lib/components/Counter.boink" "$with/src/"
sed -i 's#^import /lib/components/Counter$#import Counter#' "$with/src/app.roc"
cp -r "$with" "$without"
mkdir "$with/src/routes/about" && : >"$with/src/routes/about/.gitkeep" # an empty directory below it too
[ -f "$with/src/routes/.gitkeep" ] || bad "boink new wrote no src/routes/.gitkeep"
rm -r "$without/src/routes"
for app in "$with" "$without"; do
	out=$(cd "$app" && timeout 300 "$boink" build --roc="$roc" 2>&1) || bad "build of $app: $out"
done
[ -f "$with/src/dist/index.html" ] && [ -f "$with/src/.boink/app/app.roc" ] || bad "no site or no copy"
out=$(diff -r "$with/src/dist" "$without/src/dist" 2>&1) || bad "the sites differ: ${out:0:600}"
out=$(diff -r "$with/src/.boink" "$without/src/.boink" 2>&1) || bad "the copies in .boink/ differ: ${out:0:600}"

app=$work/routed/app
timeout 20 "$boink" new "$app" --routes --urls="$work/urls.txt" >/dev/null || bad "boink new --routes"
find "$app/src/routes" -mindepth 1 -delete
: >"$app/src/routes/.gitkeep"
want='boink: src/app.roc: the app imports `Routes`, but src/routes/ has no route file: add src/routes/Page.boink'
for cmd in check build; do
	out=$(cd "$app" && timeout 300 "$boink" $cmd --roc="$roc" 2>&1)
	rc=$?
	[ $rc = 1 ] && grep -qxF "$want" <<<"$out" || bad "$cmd with no route file: exit $rc: $out"
done

messages=$work/dev.messages log=$work/dev.log
(cd "$app" && exec python3 -I "$here/../dev_sse.py" "$messages" timeout 300 "$boink" dev --roc="$roc" --port=0 --max-builds=2 --max-seconds=200) >"$log" 2>&1 &
pid=$!
# wait_for TYPE: the message of `boink dev` to the page.
wait_for() {
	for _ in $(seq 1200); do
		grep -q "\"type\":\"$1\"" "$messages" 2>/dev/null && return 0
		kill -0 "$pid" 2>/dev/null || return 1
		sleep 0.1
	done
	return 1
}
if wait_for fail && grep -qF 'add src/routes/Page.boink' "$messages"; then
	printf '<main><h1>Home</h1></main>\n' >"$app/src/routes/Page.boink"
	if wait_for reload; then
		port=$(sed -n 's#^boink dev: http://127\.0\.0\.1:\([0-9]*\)/ .*#\1#p' "$log" | head -1)
		# A routed app answers each URL with its shell, which names boink's files from the base.
		shell=$(curl -sS --max-time 10 "http://127.0.0.1:$port/no/such/page")
		grep -qF 'src="/_boink/boot.js"' <<<"$shell" || bad "dev: not the shell of a routed app: $shell"
		[ -f "$app/src/.boink/app/Routes.roc" ] || bad "dev: no router in the copy"
	else
		bad "dev: the first route file started no good build: $(tail -20 "$log")"
	fi
else
	bad "dev: no error of the missing route file: $(tail -20 "$log")"
fi
# The second build ends the run (--max-builds=2).
[ $fail = 0 ] || kill "$pid" 2>/dev/null
wait "$pid"
[ $fail = 0 ] && echo "[routes_empty] passed"
exit $fail
