#!/usr/bin/env bash
# `boink dev` with a plugin (PL1 P14, P16): a copy of examples/plugin under boink dev on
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
# | then, the markdown plugin (PL2) and tests/plugin/markdown/Page.md in place of Page.up: |
# | prose of Page.md (a list item's text)   | level 2: `markup 1 with no build`, no build 2    |
# | a table cell of Page.md (`{n + 1}` to `{n + 2}`) | level 1: build 2                       |
# | then, `folder: "content"`, with the page as content/page.md: |
# | prose of content/page.md                | level 2, no build 2                             |
# | a new file in a new directory of content | level 1: build 2, and its module                |
# | the file moved to another directory     | level 1: build 3, and the module of the new path only |
# | the file removed                        | level 1: build 4, and no module of it           |
# | then, the Exe plugin tests/plugin/exe/vpage: the virtual module Hello is hello.txt (PL1b): |
# | markup of hello.txt (the button's text) | level 2: `markup 1 with no build`, no build 2    |
# | code of hello.txt (`n + 1` to `n + 2`)  | level 1: build 2                                |
# | then, the plugin tests/plugin/art, after a `boink check`: |
# | none (the first build)                  | the batches run once more, with `Env.dev`       |
# | a comment in app.roc                    | build 2, no batch runs, and no asset is written |
# | bytes of art/yard/1.raw, the same size  | no build: the new pack, `assets with no build`  |
# | a file of the app's assets/             | no build, `assets with no build`                |
# | bytes that the plugin refuses           | no build: the report, and the old pack stays    |
# | good bytes of the same size             | no build: the new pack                          |
# | refused bytes, then the good ones again | no build, and `mended` two times on /events     |
# | a file of art/yard of another size      | level 1: build 3, the module has the new size   |
set -u
boink=$1 roc=$2 port=$3
d=.tmp/dev-plugin
log=.tmp/dev-plugin.log
rm -rf "$d"
mkdir -p .tmp
cp -r examples/plugin "$d"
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

# The markdown plugin: a claimed `.md` file under boink dev, as the md case of run.sh.
rm -rf "$d"
cp -r examples/plugin "$d"
rm -rf "$d/.boink" "$d/Page.up"
sed -i 's|^\tupper: "plugins/upper/main.roc",|\tmd: "../../plugins/markdown/main.roc",|; s|^import upper.Upper|import md.Markdown|; s|BoinkPlugin.use(Upper.plugin, .*|BoinkPlugin.use(Markdown.plugin, { holes: Bool.True }),|' "$d/Build.roc"
cp tests/plugin/markdown/Page.md "$d/Page.md"
"$boink" dev --roc="$roc" --port="$port" --max-seconds=200 "$d/app.roc" > "$log" 2>&1 &
pid=$!
if wait_for "build 1 ok" 180; then
	sleep 0.5
	sed -i 's/^- four$/- four and five/' "$d/Page.md"
	if wait_for "markup 1 with no build (level 2)" 60; then
		if grep -qF "build 2" "$log"; then say "md prose: a build ran"; fail=1; else say "md prose ok (level 2)"; fi
	fi
	sed -i 's/{n + 1}/{n + 2}/' "$d/Page.md"
	wait_for "build 2 ok" 120 && say "md code ok (level 1)"
fi
kill "$pid" 2> /dev/null
wait "$pid" 2> /dev/null

# A folder of the markdown plugin: a change, a new file, a move and a removed file below it.
rm -rf "$d/.boink"
mkdir "$d/content"
mv "$d/Page.md" "$d/content/page.md"
sed -i 's|{ holes: Bool.True }|{ holes: Bool.True, folder: "content" }|' "$d/Build.roc"
"$boink" dev --roc="$roc" --port="$port" --max-seconds=300 "$d/app.roc" > "$log" 2>&1 &
pid=$!
if wait_for "build 1 ok" 180; then
	sleep 0.5
	sed -i 's/^- four and five$/- four/' "$d/content/page.md"
	if wait_for "markup 1 with no build (level 2)" 60; then
		if grep -qF "build 2" "$log"; then say "folder prose: a build ran"; fail=1; else say "folder prose ok (level 2)"; fi
	fi
	mkdir -p "$d/content/web/deep"
	printf '# New\n' > "$d/content/web/deep/new-page.md"
	if wait_for "build 2 ok" 120; then
		if [ -f "$d/.boink/app/WebDeepNewPage.roc" ]; then say "folder new file ok (level 1)"; else say "folder new file: no module"; fail=1; fi
	fi
	mkdir -p "$d/content/boink/deep"
	mv "$d/content/web/deep/new-page.md" "$d/content/boink/deep/new-page.md"
	if wait_for "build 3 ok" 120; then
		if [ -f "$d/.boink/app/BoinkDeepNewPage.roc" ] && [ ! -f "$d/.boink/app/WebDeepNewPage.roc" ]; then say "folder move ok (level 1)"; else say "folder move: the wrong modules"; fail=1; fi
	fi
	rm "$d/content/boink/deep/new-page.md"
	if wait_for "build 4 ok" 120; then
		if [ ! -f "$d/.boink/app/BoinkDeepNewPage.roc" ]; then say "folder removed file ok (level 1)"; else say "folder removed file: its module stays"; fail=1; fi
	fi
fi
kill "$pid" 2> /dev/null
wait "$pid" 2> /dev/null

# A virtual module (PL1b): the Exe plugin vpage gives the module Hello, the text of hello.txt,
# which its `load` names as a dep. The app's module is Hello, which no file makes.
rm -rf "$d"
cp -r examples/plugin "$d"
rm -rf "$d/.boink"
mv "$d/Page.up" "$d/hello.txt"
sed -i 's|^\t\tBoinkPlugin.use(Upper.plugin, .*|&\n\t\tExe({ name: "vpage", path: "../../tests/plugin/exe/vpage", sha256: "", options: [] }),|' "$d/Build.roc"
sed -i 's/^import Page$/import Hello/; s/Page\./Hello./g' "$d/app.roc"
"$boink" plugin pin "$d/app.roc" > "$log" 2>&1 || { say "vpage: boink plugin pin failed"; sed 's/^/    /' "$log"; fail=1; }
"$boink" dev --roc="$roc" --port="$port" --max-seconds=200 "$d/app.roc" > "$log" 2>&1 &
pid=$!
if wait_for "build 1 ok" 180; then
	sleep 0.5
	sed -i 's/>Add</>Add one</' "$d/hello.txt"
	if wait_for "markup 1 with no build (level 2)" 60; then
		if grep -qF "build 2" "$log"; then say "virtual prose: a build ran"; fail=1; else say "virtual prose ok (level 2)"; fi
	fi
	sed -i 's/n = n + 1/n = n + 2/' "$d/hello.txt"
	wait_for "build 2 ok" 120 && say "virtual code ok (level 1)"
fi
kill "$pid" 2> /dev/null
wait "$pid" 2> /dev/null

# Assets (`emit`): after the first build, the title of a stored warning is changed. A batch that runs again writes
# its record again, and then the title is the old one. The records of a check are not those of `boink dev`, because
# a plugin can make other files for `Env.dev`. run.sh (art-encode) tests that no encoder runs twice.
rm -rf "$d"
cp -r examples/plugin "$d"
rm -rf "$d/.boink"
mkdir -p "$d/art/yard" "$d/art/hall"
printf 'yard one' > "$d/art/yard/1.raw"
: > "$d/art/hall/empty.raw"
sed -i 's|^\tupper: "plugins/upper/main.roc",|&\n\tart: "../../tests/plugin/art/main.roc",|; s|^import upper.Upper|&\nimport art.Art|; s|^\t\tBoinkPlugin.use(Upper.plugin, .*|&\n\t\tBoinkPlugin.use(Art.plugin, { prefix: "Art" }),|' "$d/Build.roc"
"$boink" check --roc="$roc" "$d/app.roc" > "$log" 2>&1 || { say "assets: boink check failed"; sed 's/^/    /' "$log"; fail=1; }
emit=$d/.boink/app/plugins/art/emit
times() { (cd "$d/.boink/app" && stat -c '%n %y' assets/packs/* plugins/art/emit/*.batch plugins/art/emit/join); }
unchanged() { grep -qF "KEPT ART" "$emit"/*.batch && [ "$(times)" = "$before" ]; }
"$boink" dev --roc="$roc" --port="$port" --max-seconds=200 "$d/app.roc" > "$log" 2>&1 &
pid=$!
if wait_for "build 1 ok" 180; then
	sed -i 's/EMPTY ART/KEPT ART/' "$emit"/*.batch
	before=$(times)
	sleep 0.5
	echo '# a change of the app' >> "$d/app.roc"
	if wait_for "build 2 ok" 120; then
		if unchanged; then say "assets ok (build 2 runs no batch)"; else say "assets: build 2 made a batch again"; fail=1; fi
	fi
	pack=$d/.boink/app/assets/packs/yard.pack
	printf 'yard two' > "$d/art/yard/1.raw"
	if wait_for "assets with no build" 60; then
		if [ "$(cat "$pack")" = 'yard two' ] && ! grep -qF "build 3" "$log"; then say "assets ok (a changed file, no build)"; else say "assets: a changed file"; fail=1; fi
	fi
	mkdir -p "$d/assets"
	echo one > "$d/assets/note.txt"
	if timeout 60 bash -c 'until [ "$(grep -c "assets with no build" "$1")" = 2 ]; do sleep 0.2; done' _ "$log" && ! grep -qF "build 3" "$log"; then say "assets ok (a file of assets/, no build)"; else say "assets: a file of assets/"; fail=1; fi
	curl -sN "http://127.0.0.1:$port/__boink/events" > "$log.events" 2> /dev/null &
	events=$!
	# count FILE TEXT N: FILE has N lines with TEXT within a minute.
	count() { timeout 60 bash -c 'until [ "$(grep -cF -- "$2" "$1")" = "$3" ]; do sleep 0.2; done' _ "$@"; }
	printf 'refused' > "$d/art/yard/1.raw"
	if count "$log" "the assets failed in" 1 && [ "$(cat "$pack")" = 'yard two' ]; then say "assets ok (a refused source, the old pack stays)"; else say "assets: a refused source"; fail=1; fi
	printf 'yard six' > "$d/art/yard/1.raw"
	if count "$log" "assets with no build" 3 && [ "$(cat "$pack")" = 'yard six' ] && count "$log.events" "event: mended" 1; then say "assets ok (a good source after it)"; else say "assets: a good source after a refused one"; fail=1; fi
	printf 'refused' > "$d/art/yard/1.raw"
	count "$log" "the assets failed in" 2 || { say "assets: a source refused again"; fail=1; }
	printf 'yard six' > "$d/art/yard/1.raw"
	if count "$log.events" "event: mended" 2; then say "assets ok (the source of before)"; else say "assets: the source of before"; fail=1; fi
	kill "$events"
	if grep -qF "build 3" "$log" || grep -qF "event: reload" "$log.events"; then say "assets: a build or a page load after a refused source"; fail=1; fi
	printf 'yard three' > "$d/art/yard/1.raw"
	if wait_for "build 3 ok" 120; then
		if [ "$(cat "$pack")" = 'yard three' ] && grep -qF 'size = 10' "$d/.boink/app/ArtYARD.roc"; then say "assets ok (another size is a build)"; else say "assets: another size"; fail=1; fi
	fi
fi
kill "$pid" 2> /dev/null
wait "$pid" 2> /dev/null
if [ $fail = 0 ]; then say "all cases passed"; else say "FAILED"; fi
exit $fail
