#!/usr/bin/env bash
# `boink dev --host=desktop` (docs/TEMPLATES_DESIGN.md 12.1, "D3 boink side result"), headless:
# a copy of examples/desktop/todomvc_tpl in .tmp/dev-desktop/app/ (three levels deep, as the
# example, so the header's paths hold) runs on the dev host with a harness script
# (`--boink-check --boink-ui`, no window). The script is outside the app directory, so its
# rewrites start no build.
#
# | Step | Edit                                   | Want                                                     |
# |------|----------------------------------------|----------------------------------------------------------|
# | 1    | none: build 1, 3 todos typed           | the copy gets `keep`: `on .../ops_keep_dev.roc`          |
# | 2    | h1 text and the animate:flip value in  | no build; `dev-specs` starts `specs 1 1`; the host swaps;|
# |      | TodoMvc.boink (markup)                 | the items get the new `data-boink-animate` spec          |
# | 3    | a handler in TodoMvc.boink (code)      | build 2; build 1 ends (exit 0); dev-specs deleted;       |
# |      |                                        | `[host] dev: model kept`; the 3 todos and the new h1     |
# | 4    | h1 text again (markup)                 | `specs 2 2` against build 2's own spec; the host swaps   |
# | 5    | the new handler runs                   | then a touch ends boink (--max-builds=2), which ends the |
# |      |                                        | app (exit 0)                                             |
# The host never prints `markup N is for build M` (a stale or wrong build number).
#
# Usage: scripts/dev-desktop.sh <roc> [--mutant=build|nodelete] [--no-host-build]
# Run from anywhere, after `zig build boink` (BOINK: another boink). The first run builds the
# dev host (scripts/desktop.sh dev-host, through boink dev). --mutant: a boink with a fault
# (build: dev-specs names build+1; nodelete: dev-specs stays when an app starts), made in
# .tmp/dev-desktop-mutant/; the run must fail. Exit 0 when every check holds.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
shift
mutant="" hostbuild=()
for x in "$@"; do
	case $x in
	--mutant=*) mutant=${x#--mutant=} ;;
	--no-host-build) hostbuild=(--no-host-build) ;;
	*) echo "unknown option $x" >&2; exit 2 ;;
	esac
done
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink}
if [ -n "$mutant" ]; then
	m=$root/.tmp/dev-desktop-mutant
	rm -rf "$m" && mkdir -p "$m" && cp -r zig/boink/src "$m/src"
	python3 -I - "$m/src/dev.zig" "$mutant" <<-'PY' || exit 2
		import sys
		p, which = sys.argv[1:]
		s = open(p).read()
		old, new = {
		    "build": ('.{ x.build, x.seq }', '.{ x.build + 1, x.seq }'),
		    "nodelete": ('cwd.deleteFile(io, d.desk.specs) catch', 'if (false) cwd.deleteFile(io, d.desk.specs) catch'),
		}[which]
		assert s.count(old) == 1, "the mutant does not apply (dev.zig changed)"
		open(p, "w").write(s.replace(old, new))
	PY
	# The frontend schemas are modules (build.zig addSchemas).
	timeout 300 tools/zig/zig build-exe -OReleaseSafe --dep core_boink --dep html_boink --dep dvui_boink --dep macos_boink -Mroot="$m/src/main.zig" \
		-Mcore_boink=packages/core/boink.zon -Mhtml_boink=packages/html/boink.zon -Mdvui_boink=packages/dvui/boink.zon -Mmacos_boink=packages/macos/boink.zon -femit-bin="$m/boink" \
		--cache-dir "$m/zig-cache" --global-cache-dir "$root/.tmp/dev-desktop-zig-global" >&2 || exit 2
	# No platforms/ next to it: boink finds the tree's platforms/ under the working directory.
	boink=$m/boink
fi
[ -x "$boink" ] || { echo "no $boink: run zig build boink first" >&2; exit 1; }

w=$root/.tmp/dev-desktop
app=$w/app/app.roc tpl=$w/app/TodoMvc.boink ka=$w/ka.txt log=$w/dev.log
sdir=$w/app/.boink/app
rm -rf "$w"
mkdir -p "$w/app"
cp examples/desktop/todomvc_tpl/app.roc "$app"
cp examples/desktop/todomvc_tpl/TodoMvc.boink "$tpl"
# The todo item gets a static directive (animate:flip): level 2 must swap a template with one.
grep -q '<li animate:flip' "$tpl" || sed -i 's#<li class:completed={todo.done}#<li animate:flip class:completed={todo.done}#' "$tpl"
fails=0
bad() { echo "FAIL dev-desktop: $1"; fails=$((fails + 1)); }
ok() { echo "PASS dev-desktop: $1"; }
# Wait at most $1 s for a line of the log that matches $2.
wait_for() {
	local t=0
	while [ $t -lt $(($1 * 10)) ]; do
		grep -qE "$2" "$log" 2>/dev/null && return 0
		kill -0 "$pid" 2>/dev/null || break
		sleep 0.1
		t=$((t + 1))
	done
	grep -qE "$2" "$log" 2>/dev/null
}
step() { # seconds regex message
	if wait_for "$1" "$2"; then ok "$3"; else bad "$3 (no line matching '$2' within $1 s)"; fi
}

# Build 1: 3 todos, then (step 2) the h1 of the markup swap; the model stays.
printf '%s\n' 'expect count ".todo-list li" 0' 'type .new-todo "milk"' 'key Enter' 'type .new-todo "eggs"' 'key Enter' \
	'type .new-todo "bread"' 'key Enter' 'expect count ".todo-list li" 3' 'expect text h1 "todos"' 'expect law' \
	'expect attr ".todo-list li" data-boink-animate "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}"' 'mark ready1' \
	'until 20000 expect text h1 "my todos"' 'expect count ".todo-list li" 3' \
	'expect attr ".todo-list li" data-boink-animate "keyframes duration=123 delay=0 easing=linear frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}"' 'mark swapped1' 'wait 60000' >"$ka"
t0=$(date +%s)
timeout 500 "$boink" dev --host=desktop --roc="$roc" --max-builds=2 --max-seconds=400 ${hostbuild[@]+"${hostbuild[@]}"} "$app" \
	-- --boink-check --boink-ui "$ka" >"$log" 2>&1 &
pid=$!
step 420 '^> mark ready1' "1: build 1 runs on the dev host, 3 todos typed"
grep -q "^on .*/platforms/desktop/ops_keep_dev.roc$" "$w/app/.boink/app.keep" && ok "1: keep state on ops_keep_dev.roc (keep added to the copy)" || bad "1: keep state $(cat "$w/app/.boink/app.keep" 2>&1)"
grep -q 'markup from .*dev-specs (build 1)' "$log" && ok "1: the app has BOINK_DEV_BUILD=1" || bad "1: no BOINK_DEV_BUILD=1 line"

# Step 2: markup only.
sed -i -e 's#<h1>todos</h1>#<h1>my todos</h1>#' -e 's#<li animate:flip[^ ]* class:#<li animate:flip={{ duration: 123, easing: "linear" }} class:#' "$tpl"
grep -q 'animate:flip={{ duration: 123' "$tpl" || bad "2: the animate:flip edit was not made"
step 30 'boink dev: markup 1 with no build' "2: a markup edit runs no build"
head -1 "$sdir/dev-specs" 2>/dev/null | grep -qx 'specs 1 1' && ok "2: dev-specs starts with 'specs 1 1'" || bad "2: dev-specs head: $(head -c 40 "$sdir/dev-specs" 2>&1 | head -1)"
step 30 '\[host\] dev: markup 1 swapped' "2: the host swaps the markup"
step 30 '^> mark swapped1' "2: the new h1 shows, the 3 todos stay"

# Step 3: a handler edit (code: a build); then step 4, a markup edit against build 2.
printf '%s\n' 'expect count ".todo-list li" 3' 'expect text h1 "my todos"' 'expect text ".todo-list li:nth-child(3) label" "bread"' \
	'expect count #boink-dev-notice 0' 'expect law' 'mark ready2' \
	'until 20000 expect text h1 "our todos"' 'expect count ".todo-list li" 3' \
	'click ".destroy" @0' 'expect count ".todo-list li" 3' 'expect text .todo-count "2 items left"' 'mark done' 'wait 60000' >"$ka"
sed -i 's#<button class="destroy" onclick={|_| drop(todo)}>#<button class="destroy" onclick={|_| todo = { ..todo, done: Bool.True }}>#' "$tpl"
grep -q 'class="destroy" onclick={|_| todo = ' "$tpl" || bad "3: the handler edit was not made (TodoMvc.boink changed)"
step 300 'boink dev: build 2 ok' "3: a handler edit builds"
step 30 'boink dev: build 1 ended \(exit 0\)' "3: build 1 ends on SIGTERM with exit 0"
step 30 'boink dev: started build 2' "3: build 2 starts"
[ ! -e "$sdir/dev-specs" ] && ok "3: dev-specs deleted before the start" || bad "3: dev-specs is still there after the start"
step 30 'markup from .*dev-specs \(build 2\)' "3: the app has BOINK_DEV_BUILD=2"
step 30 '\[host\] dev: model kept \([0-9]+ bytes\)' "3: the model is kept over the build"
step 30 '^> mark ready2' "3: build 2 has the 3 todos and the h1 of the swap"
sed -i 's#<h1>my todos</h1>#<h1>our todos</h1>#' "$tpl"
step 30 'boink dev: markup 2 with no build' "4: a markup edit after the build runs no build"
head -1 "$sdir/dev-specs" 2>/dev/null | grep -qx 'specs 2 2' && ok "4: dev-specs starts with 'specs 2 2'" || bad "4: dev-specs head: $(head -c 40 "$sdir/dev-specs" 2>&1 | head -1)"
step 30 '\[host\] dev: markup 2 swapped' "4: the host swaps the markup of build 2"
step 30 '^> mark done' "5: the new handler runs on the kept model"

# The end: one more change after 2 builds ends boink, which ends the app.
touch "$app"
code=0
wait "$pid" || code=$?
[ $code -eq 0 ] && ok "5: boink dev ends (exit 0)" || bad "5: boink dev exit $code"
grep -q 'boink dev: build 2 ended (exit 0)' "$log" && ok "5: build 2 ends on SIGTERM with exit 0" || bad "5: build 2 did not end with exit 0"
grep -q '\[host\] dev: markup [0-9]* is for build' "$log" && bad "the host saw a dev-specs file of another build: $(grep -m1 'is for build' "$log")" || ok "no dev-specs file of another build"
grep -q '^FAIL\|\[host\] FAIL\|\[host\] check:' "$log" && bad "the app's log has FAIL lines: $(grep -m3 'FAIL\|check:' "$log")"
echo "dev-desktop: $(($(date +%s) - t0)) s; boink dev's lines:"
grep '^boink dev:\|\[host\] dev: \(markup\|model\)' "$log" | sed 's/^/  /'
[ $fails -eq 0 ] && echo "dev-desktop: pass" || echo "dev-desktop: $fails failed (log $log)"
[ $fails -eq 0 ]
