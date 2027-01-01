#!/usr/bin/env bash
# The plugin e2e test (PL1 P10, P9): examples/plugin through `boink build`, and the
# errors of design 3.7 in copies of it. Each case is a copy of the example in
# build/plugin-e2e/<case>/ (one level deeper than examples/plugin, so its relative paths
# hold with one more `../`), changed by the case, then built or checked with boink.
#
#   tests/plugin/run.sh <boink> <roc>        from the repo root; zig build plugin-e2e
#
# | Case    | Change                                 | Expected                                      |
# |---------|----------------------------------------|-----------------------------------------------|
# | ok      | none                                   | the wasm; Page.roc.map names Page.up; the runner is static (no PT_INTERP); a second build reuses the runner |
# | key     | a comment in plugins/upper/Upper.roc   | a second runner (a new key)                   |
# | cache   | the ok copy again                      | a stored transform under .boink/app/plugins/upper/ |
# | dep     | upper imports a package; a change there | the same tree reuses the runner; the change gives a second runner and the new output |
# | stale   | a stored output with `<script module>`  | the same boink uses it (SCRIPT); another boink build makes a new runner and a new output |
# | exe-boink | as exe, checked by another boink build | a second stored transform of the Exe plugin    |
# | dead    | a stand-in roc that dies, or prints nothing, in `version` or in the build of the runner | an error that says it; no runner. When only the first build dies, the next one gives the runner |
# | noplug  | `boink check --no-plugins`             | Page.up fails: claimed, and no plugin runs     |
# | verify  | `boink check --verify-plugins`         | passes (Upper is deterministic)                |
# | roc     | `{n + "x"}` in Page.up                 | roc's error at Page.up:13                     |
# | config  | `prefix: ""`                           | PLUGIN CONFIG at Build.roc:16                 |
# | pf-abs  | the platform by an absolute path       | roc's report on Build.roc: no absolute path of a platform |
# | web-path | `web: Web.site("www/out")`            | WEB PATH at Build.roc:16                      |
# | web-base | `Web.site("dist").base("docs/")`      | WEB BASE at Build.roc:16                      |
# | web-hash | `Web.single(..).base("/docs").urls(Hash)` | the warning WEB BASE HASH at Build.roc:16; the check passes |
# | diags   | an empty Page.up                      | the plugin's EMPTY FILE at Page.up:1:1        |
# | build   | `prefix: 3`                            | roc's report on Build.roc; no runner          |
# | crash   | tests/plugin/bad, `crash` in X.bad     | PLUGIN CRASH at X.bad with the crash text     |
# | spin    | tests/plugin/bad, `spin` in X.bad      | PLUGIN LIMIT (time, BOINK_PLUGIN_TIMEOUT_MS=1500) |
# | memory  | tests/plugin/bad, `memory` in X.bad    | PLUGIN LIMIT (memory)                         |
# | virt    | tests/plugin/virt: the virtual module Hello in place of Page.up | the wasm; .boink/app/Hello.boink from `load` |
# | art     | tests/plugin/art beside upper: `A.nums`, art/yard, art/hall, a 20 MB file | the assets, the Roc modules (boink test); the warnings, also of a second run |
# | art-again | the art copy again; then a change of one directory; then a removed directory | no hook runs; one batch runs; its asset goes |
# | art-same | art with the plugin name `assets`; check, build and test with no change after a check | no batch runs, and no asset is written |
# | art-dev | `emit --assets` as in `boink dev`; check; build; check of an app whose plugin asks for `Env.dev` | dev, dev, release, release |
# | art-name | the plugin name `claims`            | an error that names it                        |
# | art-roc | `b = 1 + "x"` in A.nums                | roc's error at A.nums:2 |
# | art-bad | art/bad, which the plugin refuses; an asset path `../up.pack` | BAD ART at the file; PLUGIN PATH |
# | art-clash | ArtYARD.roc, A.roc, assets/packs/yard.pack in the app | an error that names both |
# | art-tool | the tool tests/plugin/art/up; `boink plugin pin`; then another hash | the asset in upper case; one run for each input; PLUGIN PIN, and the tool does not run |
# | art-pack | the tool `boink-pack`; the check again; arguments that no encoder has | packed slices; no second run; PLUGIN TOOL |
# | art-open | check; `emit --assets --stdin` with the text of one file | the new text in `.boink/app-open/`, and no change in the app |
# | art-encode | check; `emit --assets` as in `boink dev`; that with a changed file; build; `emit --assets` | the runs of the encoder: one for each file, then 0, 1, 1, 0. `boink dev` takes the output of a check or a release, and a release takes none of `boink dev` |
# | art-noplug | `boink check --no-plugins` of art    | the directory art is told |
# | golden  | the ok, exe, roc, exe-roc, md, md-roc, md-cell, md-boink and md-folder-report cases | each map and report equals its golden in tests/plugin/golden/ (UPDATE_GOLDEN=1 writes them) |
# | exe     | the Exe plugin tests/plugin/exe/banner, Page.up as Page.ex; `boink plugin pin` | the wasm; Page.roc.map names Page.ex; the banner line (so: HOME unset, cwd the staged dir) |
# | exe-roc | as exe, `{n + "x"}` in Page.ex         | roc's error at Page.ex:13, through the Exe plugin's map |
# | exe-pin | as exe, a wrong `sha256`               | PLUGIN PIN at Build.roc; the plugin does not run |
# | exe-opt | as exe, `banner` empty                 | PLUGIN CONFIG at the Exe entry of Build.roc    |
# | md      | the markdown plugin (plugins/markdown) in place of upper; tests/plugin/markdown/Page.md as Page.md | the wasm; Page.boink and Page.roc.map equal their goldens |
# | md-roc  | as md, `{n * "x"}` in a paragraph       | roc's error at Page.md:25:45, through the plugin's map (golden md_roc_report.txt) |
# | md-cell | as md, `{n + "y"}` in a table cell      | roc's error at Page.md:43:15 (golden md_cell_report.txt) |
# | md-boink | as md, `{nope}` in a paragraph         | boink's NOT IN SCOPE at Page.md:25:18 (golden md_boink_report.txt) |
# | md-meta | as md, a control character in a front matter value | roc's error at its line and column in Page.md (4:9; golden md_meta_report.txt) |
# | md-block | as md, `{#if n}` in a table cell    | BLOCK LINE IN TABLE CELL at Page.md:43:10 (golden md_block_report.txt) |
# | md-elements | as md, with a static `h2`, a used `a` and `link` | the wasm; the markup of H2.boink and the use of Link in Page.boink |
# | md-elements-link | as md-elements, a link that `link` refuses | LINK at Page.md:46:3 |
# | md-elements-config | as md-elements, `{id.concat(text)}` in H2.boink | PLUGIN CONFIG at Build.roc, which names H2.boink |
# | md-hole | as md, a `{` with no `}` in a paragraph | the plugin's error UNCLOSED HOLE at Page.md:46:3 |
# | md-folder | as md, `folder: "content"`; Page.md is content/boink/page.md; content/boink/getting-started.md, content/web/getting-started.md, Intro.md beside the app | the wasm; the modules BoinkPage, BoinkGettingStarted, WebGettingStarted, Intro; maps and records of their own; a second check runs no transform |
# | md-folder-report | as md-folder, `{n * "x"}` | roc's error at content/boink/page.md:25:45 (golden md_folder_report.txt) |
# | md-folder-cmd | `explain`, `emit --parts` and `check --no-plugins` of md-folder | rows at content/boink/page.md:25:18; the module; each claimed file is told |
# | md-folder-clash | two files of the folder, a component, a Roc module and a file beside the app with one module name | an error that names both files |
# | md-folder-bad | `folder: "../x"`, a folder that is not there, a file with no module name, a link out of the app | an error of each |
# | mmd     | plugins/markdown; Diagrams.md after Page.md | 9 SVG diagrams with names, labels as text, theme and series colors, no `id`; other code blocks as before |
# | mmd-edges | a flowchart with parallel edges    | it draws (the runner is built with --opt=dev) |
# | mmd-syntax, mmd-chart, mmd-kind | a flowchart and a pie that do not parse; a `mindmap` | MERMAID at its line in Page.md |
# | md-parts | `emit --stdin --no-build --parts` of md's Page.md | one JSON object: the plugin's `.boink` text (the stage's Page.boink) and its map |
# | md-explain | `boink explain --app=` of md's Page.md; `emit --stdin --no-build` of a buffer with an unclosed hole | rows at Page.md:25:18; UNCLOSED HOLE at Page.md:46:3, the stage unchanged |
set -u
boink=$1 roc=$2
out=build/plugin-e2e
rm -rf "$out"
mkdir -p "$out"
fail=0
say() { echo "plugin-e2e: $*"; }
bad() {
	say "$1"
	[ -f "$out/$2.log" ] && sed 's/^/    /' "$out/$2.log"
	fail=1
}

# copy CASE: a fresh copy of the example, without the output of an earlier run. The copy
# is one level deeper than examples/plugin: each relative path of a header gets `../`.
copy() {
	rm -rf "${out:?}/$1"
	cp -r examples/plugin "$out/$1"
	rm -rf "$out/$1/.boink"
	find "$out/$1" -name '*.roc' -exec sed -i 's|"\.\./|"../../|' {} +
}

# build CASE: boink build of the copy to wasm on the check platform (it reads the app's `ops`).
build() {
	timeout 300 "$boink" build --roc="$roc" --opt=dev --target=wasm32 --wasm-stack-size=1048576 \
		--output="$out/$1.wasm" "$out/$1/app.roc" > "$out/$1.log" 2>&1
}

# check CASE: boink check of the copy; the log has its messages.
check() {
	timeout 300 "$boink" check --roc="$roc" "$out/$1/app.roc" > "$out/$1.log" 2>&1
}

# expect CASE TEXT...: the case failed, and its log has each TEXT.
expect() {
	local c=$1 rc=$2
	shift 2
	if [ "$rc" = 0 ]; then
		bad "$c: boink passed; it must fail" "$c"
		return
	fi
	for t in "$@"; do
		if ! grep -qF -- "$t" "$out/$c.log"; then
			bad "$c: no \"$t\" in the output" "$c"
			return
		fi
	done
	say "$c ok"
}

runners() { find "$out/$1/.boink/app/runner" -name runner -type f 2> /dev/null | wc -l; }

# ok: the example builds; the map names Page.up; a second build reuses the runner.
copy ok
if ! build ok || [ ! -s "$out/ok.wasm" ]; then
	bad "ok: boink build failed" ok
else
	exe=$(find "$out/ok/.boink/app/runner" -name runner -type f)
	stamp=$(stat -c %Y.%i "$exe")
	if ! head -1 "$out/ok/.boink/app/Page.roc.map" | grep -qx '# source Page.up'; then
		bad "ok: Page.roc.map does not name Page.up" ok
	elif ! grep -qF '<!-- MADE BY UPPER -->' "$out/ok/.boink/app/Page.boink"; then
		bad "ok: the copy has no plugin output (Page.boink)" ok
	elif ! python3 -I -c '
import struct, sys
d = open(sys.argv[1], "rb").read()
off, = struct.unpack_from("<Q", d, 32); size, n = struct.unpack_from("<HH", d, 54)
sys.exit(any(struct.unpack_from("<I", d, off + i * size)[0] == 3 for i in range(n)))
' "$exe"; then
		bad "ok: the runner has an interpreter (PT_INTERP): it is not static" ok
	elif ! build ok; then
		bad "ok: the second boink build failed" ok
	elif [ "$(runners ok)" != 1 ] || [ "$(stat -c %Y.%i "$exe")" != "$stamp" ]; then
		bad "ok: the second build did not reuse the runner" ok
	else
		say "ok ok (the wasm, the map at Page.up, a static runner, the runner reused)"
	fi
	# key: a change to the plugin's code is a new key, so a new runner.
	echo '# a change of the plugin' >> "$out/ok/plugins/upper/Upper.roc"
	if ! check ok; then
		bad "key: boink check failed" ok
	elif [ "$(runners ok)" != 2 ]; then
		bad "key: a change of Upper.roc did not build a second runner ($(runners ok))" ok
	else
		say "key ok"
	fi
	# cache: the transform of Page.up is stored (P13).
	if [ -z "$(find "$out/ok/.boink/app/plugins/upper" -maxdepth 1 -type f -name '[0-9a-f]*[0-9a-f]' 2> /dev/null)" ]; then
		bad "cache: no stored transform under .boink/app/plugins/upper" ok
	else
		say "cache ok"
	fi
	timeout 300 "$boink" check --roc="$roc" --no-plugins "$out/ok/app.roc" > "$out/noplug.log" 2>&1
	expect noplug $? "Page.up: the plugin \`upper\` claims this file, and --no-plugins runs no plugin"
	if timeout 300 "$boink" check --roc="$roc" --verify-plugins "$out/ok/app.roc" > "$out/verify.log" 2>&1; then
		say "verify ok"
	else
		bad "verify: boink check --verify-plugins failed" verify
	fi
fi

# boink2: this boink with one more byte, which is another build of the same version.
boink2=$out/boink2
cp "$boink" "$boink2" && printf x >> "$boink2"
# check2 CASE: as check, by that other build.
check2() {
	timeout 300 "$boink2" check --roc="$roc" "$out/$1/app.roc" > "$out/$1.log" 2>&1
}

# dep: a package that the plugin's package imports is part of the runner's key. The header
# of Build.roc does not name it.
copy dep
mkdir -p "$out/dep/helper"
printf 'package\n\t[Helper]\n\t{}\n' > "$out/dep/helper/main.roc"
printf 'Helper :: [].{\n\tmark : Str\n\tmark = "ONE "\n}\n' > "$out/dep/helper/Helper.roc"
sed -i 's|^\t\tplugin: .*|&\n\t\thelper: "../../helper/main.roc",|' "$out/dep/plugins/upper/main.roc"
sed -i 's|^import plugin.BoinkPlugin.*|&\nimport helper.Helper|; s|<!-- ${|<!-- ${Helper.mark}${|' "$out/dep/plugins/upper/Upper.roc"
made=$out/dep/.boink/app/Page.boink
if ! check dep || ! grep -qF '<!-- ONE MADE BY UPPER -->' "$made"; then
	bad "dep: boink check failed, or the output has no mark" dep
elif ! check dep || [ "$(runners dep)" != 1 ]; then
	bad "dep: the same tree did not reuse the runner" dep
else
	sed -i 's/ONE /TWO /' "$out/dep/helper/Helper.roc"
	if ! check dep || [ "$(runners dep)" != 2 ] || ! grep -qF '<!-- TWO MADE BY UPPER -->' "$made"; then
		bad "dep: a change of the imported package did not rerun the plugin ($(runners dep) runners)" dep
	else
		say "dep ok"
	fi
fi

# stale: a stored output that this boink refuses, as one of an older boink. The same build
# uses it (so an unchanged tree runs no transform); another build does not.
copy stale
if ! check stale; then
	bad "stale: boink check failed" stale
else
	sed -i 's|"text":"|&<script module lang=\\"roc\\">\\n</script>\\n|' "$out/stale/.boink/app/plugins/upper/"[0-9a-f]*[0-9a-f]
	if check stale || ! grep -qF 'SCRIPT' "$out/stale.log"; then
		bad "stale: the same boink did not use the stored output" stale
	elif ! check2 stale || [ "$(runners stale)" != 2 ]; then
		bad "stale: another boink build used the stored output ($(runners stale) runners)" stale
	else
		say "stale ok"
	fi
fi

# roc: roc's type error in a hole, told at Page.up.
copy roc
sed -i 's/{n}/{n + "x"}/' "$out/roc/Page.up"
check roc
expect roc $? "$out/roc/Page.up:13:"

# config: `Err(text)` from configure.
copy config
sed -i 's/prefix: "made by upper"/prefix: ""/' "$out/config/Build.roc"
check config
expect config $? "── ● PLUGIN CONFIG ── $out/config/Build.roc:16:" '`prefix` is empty'

# pf-abs: roc takes no absolute path of a platform, and says so. boink finds the host there.
# roc breaks a line after 76 characters, so the check takes the first 60 of the path.
copy pf-abs
pf_abs=$PWD/platforms/plugin/main.roc
sed -i "s|platform \"[^\"]*\"|platform \"$pf_abs\"|" "$out/pf-abs/Build.roc"
check pf-abs
expect pf-abs $? "Absolute paths are not allowed for platform specifications." "${pf_abs:0:60}" "the plugin runner did not build from $out/pf-abs/Build.roc"

# web: the `web` field of Build.roc (RT16a), asked of the runner after `configure` and checked.
# webcase CASE WEB: a copy whose Build.roc has `web: WEB` (line 16).
webcase() {
	copy "$1"
	sed -i "s|^import plugin.Build\$|&\nimport plugin.Web|; s|^build = Build.{\$|&\n\t\tweb: $2,|" "$out/$1/Build.roc"
}
webcase web-path 'Web.site("www/out")'
check web-path
expect web-path $? "── ● WEB PATH ── $out/web-path/Build.roc:16:" 'The output path `www/out` of `Web` is inside `www`'
webcase web-base 'Web.site("dist").base("docs/")'
check web-base
expect web-base $? "── ● WEB BASE ── $out/web-base/Build.roc:16:" 'The base `docs/` of `Web` does not start with `/`'
# A base with Hash URLs is a warning; the check passes. A good web value passes silently.
webcase web-hash 'Web.single("app.html").base("/docs").urls(Hash)'
if ! check web-hash; then
	bad "web-hash: boink check failed; WEB BASE HASH is a warning" web-hash
elif ! grep -qF "── ○ WEB BASE HASH ── $out/web-hash/Build.roc:16:" "$out/web-hash.log"; then
	bad "web-hash: no WEB BASE HASH warning at Build.roc:16" web-hash
else
	say "web-hash ok"
fi

# diags: the plugin's own messages, at the file.
copy diags
: > "$out/diags/Page.up"
check diags
expect diags $? "── ● EMPTY FILE ── $out/diags/Page.up:1:1" 'The plugin `upper` reports this.'

# build: a wrong option type is roc's error in Build.roc; no runner.
copy build
sed -i 's/prefix: "made by upper"/prefix: 3/' "$out/build/Build.roc"
check build
expect build $? "Build.roc" "boink: the plugin runner did not build from $out/build/Build.roc"
[ "$(find "$out/build/.boink/app/runner" -type f ! -name lock 2> /dev/null | wc -l)" = 0 ] || bad "build: a runner or a part of one was stored" build

# crash, spin, memory: tests/plugin/bad.
for c in crash spin memory; do
	copy $c
	sed -i 's|^\tupper: "plugins/upper/main.roc",|\tbad: "../../../tests/plugin/bad/main.roc",|; s|^import upper.Upper|import bad.Bad|; s|BoinkPlugin.use(Upper.plugin, .*|BoinkPlugin.use(Bad.plugin, {}),|' "$out/$c/Build.roc"
	rm "$out/$c/Page.up"
	sed -i 's/^import Page$//; s/Page\./X./g' "$out/$c/app.roc"
	echo "$c" > "$out/$c/X.bad"
done
check crash
expect crash $? "── ● PLUGIN CRASH ── $out/crash/X.bad:1:1" "the bad plugin crashes on purpose"
start=$(date +%s)
BOINK_PLUGIN_TIMEOUT_MS=1500 check spin
rc=$?
took=$(($(date +%s) - start))
expect spin $rc "── ● PLUGIN LIMIT ── $out/spin/X.bad:1:1" "within 1500 ms"
[ $took -lt 60 ] || bad "spin: boink took $took s" spin
check memory
expect memory $? "── ● PLUGIN LIMIT ── $out/memory/X.bad:1:1" "the memory limit"

# virt: a virtual module (P15). The app's module is Hello, which no file makes.
copy virt
sed -i 's|^\tupper: "plugins/upper/main.roc",|\tvirt: "../../../tests/plugin/virt/main.roc",|; s|^import upper.Upper|import virt.Virt|; s|BoinkPlugin.use(Upper.plugin, .*|BoinkPlugin.use(Virt.plugin, { greeting: "hello from virt" }),|' "$out/virt/Build.roc"
rm "$out/virt/Page.up"
sed -i 's/^import Page$/import Hello/; s/Page\./Hello./g' "$out/virt/app.roc"
if ! build virt || [ ! -s "$out/virt.wasm" ]; then
	bad "virt: boink build failed" virt
elif ! grep -qF '<p id="hello">hello from virt</p>' "$out/virt/.boink/app/Hello.boink"; then
	bad "virt: no Hello.boink from load" virt
else
	say "virt ok (the wasm, Hello from load)"
fi

# art: files and Roc modules from bytes (`emit`), and a Roc module from a claimed file.
art_copy() { # CASE: the example with the plugin tests/plugin/art after upper
	copy "$1"
	mkdir -p "$out/$1/art/yard" "$out/$1/art/hall"
	printf 'yard one ' > "$out/$1/art/yard/1.raw"
	printf 'two' > "$out/$1/art/yard/2.raw"
	: > "$out/$1/art/hall/empty.raw"
	printf 'a = 1\nb = 2\nc = 3' > "$out/$1/A.nums"
	printf 'a = 1' > "$out/$1/B.nums"
	sed -i 's|^\tupper: "plugins/upper/main.roc",|&\n\tart: "../../../tests/plugin/art/main.roc",|; s|^import upper.Upper|&\nimport art.Art|; s|^\t\tBoinkPlugin.use(Upper.plugin, .*|&\n\t\tBoinkPlugin.use(Art.plugin, { prefix: "Art" }),|' "$out/$1/Build.roc"
	sed -i 's/^import Page$/import Page\nimport A\nimport B\nimport ArtYARD\nimport ArtHALL\nimport ArtIndex/' "$out/$1/app.roc"
	printf '\nexpect A.a + A.b + A.c + B.a == 7 and ArtYARD.path == "packs/yard.pack" and ArtYARD.size == 12 and ArtHALL.size == 0 and ArtIndex.names == "hall yard"\n' >> "$out/$1/app.roc"
}
apptest() { timeout 300 "$boink" test --roc="$roc" "$out/$1/app.roc" > "$out/$1.log" 2>&1; }
art_copy art
d=$out/art
assets=$d/.boink/app/assets
if ! apptest art; then
	bad "art: boink test failed" art
elif [ "$(cat "$assets/packs/yard.pack")" != "yard one two" ] || [ -s "$assets/packs/hall.pack" ]; then
	bad "art: the assets are not the bytes of the files" art
elif ! grep -qF "── ○ EMPTY ART ── $d/art/hall/empty.raw:1:1" "$out/art.log" || ! grep -qF "── ○ FEW NUMBERS ── $d/B.nums:1:1" "$out/art.log"; then
	bad "art: the warnings are not at their files" art
else
	say "art ok"
fi
# art-again: the records of the batches say which hooks ran.
records() { (cd "$d/.boink/app/plugins/art/emit" && stat -c '%n %Y.%y' -- *.batch join); }
before=$(records)
pack=$(stat -c %y "$assets/packs/yard.pack")
if ! apptest art || [ "$(records)" != "$before" ] || [ "$(stat -c %y "$assets/packs/yard.pack")" != "$pack" ]; then
	bad "art-again: a build with no change made a batch again" art
elif ! grep -qF "EMPTY ART" "$out/art.log" || ! grep -qF "FEW NUMBERS" "$out/art.log"; then
	bad "art-again: a stored output lost its warning" art
else
	# 20 MB with every byte value.
	python3 -I -c 'import sys; open(sys.argv[1], "wb").write(bytes(range(256)) * 78125)' "$d/art/yard/2.raw"
	sed -i 's/ArtYARD.size == 12/ArtYARD.size == 20000009/' "$d/app.roc"
	if ! apptest art || [ "$(records | sort | comm -13 <(sort <<< "$before") - | wc -l)" != 1 ]; then
		bad "art-again: a change of one directory did not make one batch again" art
	elif ! cat "$d/art/yard/1.raw" "$d/art/yard/2.raw" | cmp -s - "$assets/packs/yard.pack"; then
		bad "art-again: the 20 MB asset is not the bytes of the files" art
	else
		rm -r "$d/art/hall"
		sed -i '/^import ArtHALL$/d; s/ArtHALL.size == 0/True/; s/"hall yard"/"yard"/' "$d/app.roc"
		if ! apptest art || [ -e "$assets/packs/hall.pack" ] || [ -e "$d/.boink/app/ArtHALL.roc" ]; then
			bad "art-again: the output of a removed directory stays" art
		else
			say "art-again ok"
		fi
	fi
fi
timeout 60 "$boink" check --roc="$roc" --no-plugins "$d/app.roc" > "$out/art-noplug.log" 2>&1
expect art-noplug $? "$d/art: a plugin makes modules and assets from this directory"
rm "$d/art/yard/2.raw" "$assets/packs/yard.pack"

# named_copy CASE NAME: the art copy, where the plugin has the name NAME.
named_copy() {
	art_copy "$1"
	rm -rf "${out:?}/$1-plugin"
	cp -r tests/plugin/art "$out/$1-plugin"
	sed -i "s|^\t\tname: \"art\",|\t\tname: \"$2\",|" "$out/$1-plugin/Art.roc"
	sed -i "s|../../../tests/plugin/art/main.roc|../$1-plugin/main.roc|" "$out/$1/Build.roc"
}

# art-dev: a build does not take the files of `boink dev`, and a check takes both.
art_copy art-dev
d=$out/art-dev
sed -i 's|{ prefix: "Art" }|{ prefix: "Art", kind: "" }|' "$d/Build.roc"
sed -i 's/ArtYARD.size == 12/ArtYARD.size > 12/; s/ArtHALL.size == 0/ArtHALL.size > 0/' "$d/app.roc"
kinds=
for step in dev check build check; do
	case $step in
		dev) timeout 300 "$boink" emit --app="$d/app.roc" --roc="$roc" --assets > "$out/art-dev.log" 2>&1 ;;
		*) $step art-dev ;;
	esac
	kinds+=" $(cut -c13- "$d/.boink/app/assets/packs/yard.pack")"
done
if [ "$kinds" != " dev dev release release" ]; then
	bad "art-dev: the packs are of the builds$kinds" art-dev
else
	say "art-dev ok"
fi

# art-open: the text of an editor in place of a file. The app of the last build stays as it is.
art_copy art-open
d=$out/art-open
yard() { cat "$d/.boink/$1/assets/packs/yard.pack"; }
check art-open
before=$(yard app; cat "$d/.boink/app/plugins/art/emit/sources")
if ! printf 'THREE' | timeout 300 "$boink" emit --app="$d/app.roc" --roc="$roc" --assets --stdin art/yard/2.raw > "$out/art-open.log" 2>&1; then
	bad "art-open: emit failed" art-open
elif [ "$(yard app-open)" != "$(yard app | sed 's/two/THREE/')" ]; then
	bad "art-open: the pack is $(yard app-open)" art-open
elif [ "$before" != "$(yard app; cat "$d/.boink/app/plugins/art/emit/sources")" ] || [ "$(cat "$d/art/yard/2.raw")" != two ]; then
	bad "art-open: a file of the app changed" art-open
elif ! printf 'two' | timeout 300 "$boink" emit --app="$d/app.roc" --roc="$roc" --assets --stdin art/yard/2.raw > "$out/art-open.log" 2>&1 || [ "$(yard app-open)" != "$(yard app)" ]; then
	bad "art-open: the second text is not there" art-open
else
	say "art-open ok"
fi

# art-same: the title of a stored warning is changed. A batch that runs again writes its record
# again, and then the title is the old one.
named_copy art-same assets
d=$out/art-same
if ! check art-same; then
	bad "art-same: boink check failed" art-same
else
	emit=$d/.boink/app/plugins/assets/emit
	sed -i 's/EMPTY ART/KEPT ART/' "$emit"/*.batch
	same=1
	times() { (cd "$d/.boink/app" && stat -c '%n %y' assets/packs/* plugins/assets/emit/*.batch plugins/assets/emit/join); }
	before=$(times)
	for command in check build apptest; do
		if ! "$command" art-same || ! grep -qF "KEPT ART" "$emit"/*.batch || [ "$(times)" != "$before" ]; then
			bad "art-same: $command with no change made a batch again" art-same
			same=0
		fi
	done
	[ $same = 0 ] || say "art-same ok"
fi

named_copy art-name claims
check art-name
expect art-name $? 'A plugin is named `claims`. That name is the name of a file'

art_copy art-roc
printf 'a = 1\nb = 1 + "x"\nc = 3' > "$out/art-roc/A.nums"
check art-roc
expect art-roc $? "$out/art-roc/A.nums:2:" 'b = 1 + "x"'

art_copy art-bad
mkdir "$out/art-bad/art/bad"
printf 'x' > "$out/art-bad/art/bad/x.raw"
check art-bad
expect art-bad $? "── ● BAD ART ── $out/art-bad/art/bad/x.raw:1:1" 'The plugin `art` reports this.'
mv "$out/art-bad/art/bad" "$out/art-bad/art/up"
check art-bad
expect art-bad $? "── ● PLUGIN PATH ── $out/art-bad/Build.roc:" "../up.pack"
[ -e "$out/art-bad/.boink/app/up.pack" ] && bad "art-bad: an asset is outside of the assets" art-bad

art_copy art-clash
d=$out/art-clash
mkdir -p "$d/assets/packs"
for c in "ArtYARD.roc" "A.roc" "assets/packs/yard.pack"; do
	printf 'x = 1\n' > "$d/$c"
	if check art-clash || ! grep -qF "$d/$c" "$out/art-clash.log"; then
		bad "art-clash: $c is not an error that names it" art-clash
	fi
	rm "$d/$c"
done
if check art-clash; then say "art-clash ok"; else bad "art-clash: the check fails with no clash" art-clash; fi

# art-tool: a tool runs when Build.roc has its hash.
art_copy art-tool
d=$out/art-tool
sed -i 's|{ prefix: "Art" }|{ prefix: "Art", tool: { name: "up", path: "../../../tests/plugin/art/up", sha256: "" } }|' "$d/Build.roc"
check art-tool
expect art-tool $? "── ● PLUGIN PIN ── $d/Build.roc:" "boink plugin pin"
if [ -e "$d/runs" ]; then
	bad "art-tool: a tool with no pin ran" art-tool
elif ! "$boink" plugin pin "$d/app.roc" > "$out/art-tool.log" 2>&1 || ! apptest art-tool; then
	bad "art-tool: boink failed after boink plugin pin" art-tool
elif [ "$(cat "$d/.boink/app/assets/packs/yard.pack")" != "YARD ONE TWO" ] || [ "$(wc -l < "$d/runs")" != 3 ]; then
	bad "art-tool: not one run of the tool for each file" art-tool
else
	printf 'yard 1 ' > "$d/art/yard/1.raw"
	sed -i 's/ArtYARD.size == 12/ArtYARD.size == 10/' "$d/app.roc"
	if ! apptest art-tool || [ "$(wc -l < "$d/runs")" != 4 ]; then
		bad "art-tool: a change of one file did not run the tool once" art-tool
	else
		say "art-tool ok (one run for each input)"
	fi
fi

# art-pack: the encoders of asset packs in the plugin runner. A slice starts with its kind (1: bytes).
art_copy art-pack
d=$out/art-pack
ops=$d/.boink/plugin-ops
sed -i 's|{ prefix: "Art" }|{ prefix: "Art", pack: ["bytes"] }|' "$d/Build.roc"
if ! check art-pack || [ "$(od -An -tu1 -N1 "$d/.boink/app/assets/packs/yard.pack" | tr -d ' ')" != 1 ]; then
	bad "art-pack: the assets are not packed slices" art-pack
else
	before=$(cd "$ops" && stat -c '%n %y' *)
	if ! check art-pack || [ "$(cd "$ops" && stat -c '%n %y' *)" != "$before" ]; then
		bad "art-pack: the second check encoded again" art-pack
	else
		sed -i 's|pack: \["bytes"\]|pack: ["zip"]|' "$d/Build.roc"
		check art-pack
		expect art-pack $? "── ● PLUGIN TOOL ── $d/Build.roc:" "no encoder with these arguments"
		sed -i 's|pack: \["zip"\]|pack: ["bytes", "v0"]|' "$d/Build.roc"
		check art-pack
		expect art-pack $? "── ● PLUGIN TOOL ── $d/Build.roc:" "zig build host boink plugin-host"
	fi
fi

# art-encode: a picture that a check or a release has encoded is not encoded again for `boink dev`.
art_copy art-encode
d=$out/art-encode
sed -i 's|{ prefix: "Art" }|{ prefix: "Art", pack: ["bytes"] }|' "$d/Build.roc"
# The size of a slice is not that of its file.
sed -i 's/ArtYARD.size == 12/ArtYARD.size > 0/; s/ArtHALL.size == 0/ArtHALL.size > 0/' "$d/app.roc"
count=0 runs=
for step in check dev change build dev; do
	case $step in
		check | build) $step art-encode ;;
		*)
			[ $step = change ] && printf 'another yard' > "$(ls "$d"/art/yard/*.raw | head -1)"
			timeout 300 "$boink" emit --app="$d/app.roc" --roc="$roc" --assets > "$out/art-encode.log" 2>&1
			;;
	esac
	files=$(ls "$d/.boink/plugin-ops" | wc -l)
	runs+=" $((files - count))"
	count=$files
done
if [ "$runs" = " $(ls "$d"/art/{yard,hall}/*.raw | wc -l) 0 1 1 0" ]; then say "art-encode ok"; else bad "art-encode: the encoder ran$runs times" art-encode; fi

# exe: an Exe plugin (P12) next to the Roc plugin. Page.up is Page.ex, so the Exe plugin
# makes the module Page. HOME is set here: the plugin fails when boink passes it on.
exe_copy() {
	copy "$1"
	mv "$out/$1/Page.up" "$out/$1/Page.ex"
	sed -i 's|^\t\tBoinkPlugin.use(Upper.plugin, .*|&\n\t\tExe({ name: "banner", path: "../../../tests/plugin/exe/banner", sha256: "", options: [Str("banner", "made by exe")] }),|' "$out/$1/Build.roc"
	if ! "$boink" plugin pin "$out/$1/app.roc" > "$out/$1.pin" 2>&1; then
		bad "$1: boink plugin pin failed" "$1"
	elif ! grep -qF "  ../../../tests/plugin/exe/banner" "$out/$1.pin" || ! grep -qF "sha256: \"$(sha256sum tests/plugin/exe/banner | cut -c1-64)\"" "$out/$1/Build.roc"; then
		bad "$1: boink plugin pin did not write the hash" "$1"
	fi
}
export HOME=${HOME:-/nonexistent}
exe_copy exe
if ! build exe || [ ! -s "$out/exe.wasm" ]; then
	bad "exe: boink build failed" exe
elif ! head -1 "$out/exe/.boink/app/Page.roc.map" | grep -qx '# source Page.ex'; then
	bad "exe: Page.roc.map does not name Page.ex" exe
elif ! grep -qF '<!-- made by exe -->' "$out/exe/.boink/app/Page.boink"; then
	bad "exe: the copy has no Exe plugin output (Page.boink)" exe
else
	say "exe ok (the wasm, the map at Page.ex, PATH and BOINK_* only, the staged directory)"
fi
# exe-boink: an Exe plugin's stored output is of one boink build too.
stored() { find "$out/$1/.boink/app/plugins/banner" -maxdepth 1 -type f -name '[0-9a-f]*[0-9a-f]' | wc -l; }
exe_copy exe-boink
if ! check exe-boink || ! check exe-boink || [ "$(stored exe-boink)" != 1 ]; then
	bad "exe-boink: the same boink did not reuse the stored output ($(stored exe-boink))" exe-boink
elif ! check2 exe-boink || [ "$(stored exe-boink)" != 2 ]; then
	bad "exe-boink: another boink build used the stored output" exe-boink
else
	say "exe-boink ok"
fi
exe_copy exe-roc
sed -i 's/{n}/{n + "x"}/' "$out/exe-roc/Page.ex"
check exe-roc
expect exe-roc $? "$out/exe-roc/Page.ex:13:"
exe_copy exe-pin
sed -i 's/sha256: "[0-9a-f]*"/sha256: "00ff"/' "$out/exe-pin/Build.roc"
check exe-pin
expect exe-pin $? "── ● PLUGIN PIN ── $out/exe-pin/Build.roc:17:" "pinned  00ff" "boink plugin pin"
[ -d "$out/exe-pin/.boink/app" ] && [ -n "$(ls "$out/exe-pin/.boink/app"/*.boink 2> /dev/null)" ] && bad "exe-pin: a template was made" exe-pin
exe_copy exe-opt
sed -i 's/Str("banner", "made by exe")/Str("banner", "")/' "$out/exe-opt/Build.roc"
check exe-opt
expect exe-opt $? "── ● PLUGIN CONFIG ── $out/exe-opt/Build.roc:17:" '`banner` is empty'

# md: the markdown plugin (PL2). Page.md has the scripts and markup of Page.up, and markdown.
md_copy() { # CASE: the ok case with the markdown plugin and tests/plugin/markdown/Page.md
	copy "$1"
	sed -i 's|^\tupper: "plugins/upper/main.roc",|\tmd: "../../../plugins/markdown/main.roc",|; s|^import upper.Upper|import md.Markdown|; s|BoinkPlugin.use(Upper.plugin, .*|BoinkPlugin.use(Markdown.plugin, { holes: Bool.True }),|' "$out/$1/Build.roc"
	rm "$out/$1/Page.up"
	cp tests/plugin/markdown/Page.md "$out/$1/Page.md"
	# No component: the plugin does not get it (a brace with no `}` would be UNCLOSED HOLE).
	printf '# About\n\nA {brace.\n' > "$out/$1/README.md"
}
md_copy md
if ! build md || [ ! -s "$out/md.wasm" ]; then
	bad "md: boink build failed" md
elif ! head -1 "$out/md/.boink/app/Page.roc.map" | grep -qx '# source Page.md'; then
	bad "md: Page.roc.map does not name Page.md" md
else
	say "md ok (the wasm, the map at Page.md)"
fi

# md-roc: roc's type error in a hole of a markdown paragraph, told at Page.md.
md_copy md-roc
sed -i 's/{n \* 2}/{n * "x"}/' "$out/md-roc/Page.md"
check md-roc
expect md-roc $? "$out/md-roc/Page.md:25:45"

# md-cell: roc's type error in a hole of a table cell, at its column in Page.md.
md_copy md-cell
sed -i 's/{n + 1}/{n + "y"}/' "$out/md-cell/Page.md"
check md-cell
expect md-cell $? "$out/md-cell/Page.md:43:15"

# md-boink: boink's own error (a name not in scope) in a hole of a paragraph, at Page.md.
md_copy md-boink
sed -i 's|^The count is <b>{n}</b>|The count is <b>{nope}</b>|' "$out/md-boink/Page.md"
check md-boink
expect md-boink $? "NOT IN SCOPE" "$out/md-boink/Page.md:25:18"

# md-hole: a `{` with no `}` in its paragraph, the plugin's error at Page.md.
md_copy md-hole
printf '\nA {broken hole.\n' >> "$out/md-hole/Page.md"
check md-hole
expect md-hole $? "UNCLOSED HOLE" "$out/md-hole/Page.md:46:3"

# md-meta: roc's error in a field of `meta`, at the line and column in the front matter of
# Page.md (each field is a line of its own in Page.boink, with an anchor at its key).
md_copy md-meta
sed -i 's/^tags: .*/&\nnote: "a\x01b"/' "$out/md-meta/Page.md"
check md-meta
expect md-meta $? "$out/md-meta/Page.md:4:9" "nonprintable"

# md-block: a block line in a table cell, the plugin's error at the `{` in its cell.
md_copy md-block
sed -i 's/{n + 1}/{#if n}/' "$out/md-block/Page.md"
check md-block
expect md-block $? "BLOCK LINE IN TABLE CELL" "$out/md-block/Page.md:43:10" "cannot be in a table cell"

# md-elements: components of the app draw elements of the page. `h2` is a copy of the
# component's markup, `a` is a use of the component, and `link` checks each destination.
elements_copy() { # CASE: the md case with H2.boink, Link.boink and their options
	md_copy "$1"
	printf '<script lang="roc" component>\nProps : { id : Str, text : Str }\n</script>\n\n<h2 id={id}><a href="#{id}">#</a> {@render children()}</h2>\n' > "$out/$1/H2.boink"
	printf '<script lang="roc" component>\nProps : { href : Str }\n</script>\n\n<a class="link" href={href}>{@render children()}</a>\n' > "$out/$1/Link.boink"
	sed -i 's|^import md.Markdown|&\nimport "H2.boink" as h2 : Str\nimport "Link.boink" as link : Str|; s|{ holes: Bool.True }|{ holes: Bool.True, elements: { h2: Static("H2", h2), a: Use("Link", link) }, link: \|to\| if (to.starts_with("https:")) Ok("${to}?x") else Err("The site has no page `${to}`.") }|' "$out/$1/Build.roc"
}
elements_copy md-elements
page=$out/md-elements/.boink/app/Page.boink
if ! build md-elements || [ ! -s "$out/md-elements.wasm" ]; then
	bad "md-elements: boink build failed" md-elements
elif ! grep -qxF '<h2 id="the-table"><a href="#the-table">#</a> The table</h2>' "$page"; then
	bad "md-elements: Page.boink has no copy of the markup of H2.boink" md-elements
elif ! grep -qF '<Link href={"https://example.com/guide?x"}>the guide</Link>' "$page" || ! grep -qx 'import Link' "$page"; then
	bad "md-elements: Page.boink has no use of Link" md-elements
else
	say "md-elements ok"
fi
elements_copy md-elements-link
printf '\nA [page](/nope).\n' >> "$out/md-elements-link/Page.md"
check md-elements-link
expect md-elements-link $? "── ● LINK ── $out/md-elements-link/Page.md:46:3" 'The site has no page `/nope`.'
elements_copy md-elements-config
sed -i 's/<h2 id={id}>/<h2 id={id.concat(text)}>/' "$out/md-elements-config/H2.boink"
check md-elements-config
expect md-elements-config $? "── ● PLUGIN CONFIG ── $out/md-elements-config/Build.roc:18:" 'H2.boink: `{id.concat(text)}` is not a value that is known at build time.'

# md-folder: `.md` files in a folder of the app. The page of the app is one of them.
folder_copy() { # CASE
	md_copy "$1"
	mkdir -p "$out/$1/content/boink" "$out/$1/content/web"
	mv "$out/$1/Page.md" "$out/$1/content/boink/page.md"
	printf '# Boink\n' > "$out/$1/content/boink/getting-started.md"
	printf '# Web\n' > "$out/$1/content/web/getting-started.md"
	printf '# Intro\n' > "$out/$1/Intro.md"
	sed -i 's|{ holes: Bool.True }|{ holes: Bool.True, folder: "content" }|' "$out/$1/Build.roc"
	sed -i 's/^import Page$/import BoinkPage\nimport BoinkGettingStarted\nimport WebGettingStarted\nimport Intro/; s/Page\.\([A-Za-z]\)/BoinkPage.\1/g' "$out/$1/app.roc"
	printf '\nexpect BoinkGettingStarted.headings.map(|h| h.text) == ["Boink"] and WebGettingStarted.headings.map(|h| h.text) == ["Web"] and Intro.headings.len() == 1\n' >> "$out/$1/app.roc"
}
folder_copy md-folder
copy_dir=$out/md-folder/.boink/app
if ! build md-folder || [ ! -s "$out/md-folder.wasm" ]; then
	bad "md-folder: boink build failed" md-folder
elif ! timeout 300 "$boink" test --roc="$roc" "$out/md-folder/app.roc" > "$out/md-folder.log" 2>&1; then
	bad "md-folder: boink test failed" md-folder
elif ! head -1 "$copy_dir/BoinkPage.roc.map" | grep -qx '# source content/boink/page.md' || ! grep -qF 'edit content/boink/page.md' "$copy_dir/BoinkPage.roc"; then
	bad "md-folder: BoinkPage does not name content/boink/page.md" md-folder
elif [ "$(cd "$copy_dir/plugins/markdown" && echo *.key)" != "Intro.md.key content%2Fboink%2Fgetting-started.md.key content%2Fboink%2Fpage.md.key content%2Fweb%2Fgetting-started.md.key" ]; then
	bad "md-folder: the records are not one for each file" md-folder
else
	stored_md() { find "$copy_dir/plugins/markdown" -type f -name '[0-9a-f]*[0-9a-f]' ! -name '*.*' | wc -l; }
	n=$(stored_md)
	printf '# Web 2\n' > "$out/md-folder/content/web/getting-started.md"
	if ! check md-folder || [ "$n" != 4 ] || [ "$(stored_md)" != 5 ]; then
		bad "md-folder: a change of one file did not make one output again ($n, then $(stored_md))" md-folder
	elif ! grep -q 'Web 2' "$copy_dir/WebGettingStarted.boink" || ! grep -q '>Boink<' "$copy_dir/BoinkGettingStarted.boink"; then
		bad "md-folder: the two getting-started.md are mixed" md-folder
	else
		say "md-folder ok"
	fi
fi
page=$out/md-folder/content/boink/page.md
timeout 60 "$boink" explain --app="$out/md-folder/app.roc" --roc="$roc" "$page" > "$out/md-folder-cmd.log" 2>&1
grep -qx 'content/boink/page.md:25:18  hole  text  reads n' "$out/md-folder-cmd.log" || bad "md-folder-cmd: no row at content/boink/page.md:25:18" md-folder-cmd
# The same file, named from the app directory.
timeout 60 "$boink" explain --app="$out/md-folder/app.roc" --roc="$roc" content/boink/page.md 2>&1 | cmp -s - "$out/md-folder-cmd.log" || bad "md-folder-cmd: another report for the path from the app directory" md-folder-cmd
# A new file, not saved yet; a file of a directory that is no folder of the plugin (exit 4).
printf '# New\n' | timeout 60 "$boink" emit --app="$out/md-folder/app.roc" --roc="$roc" --stdin --no-build --parts "$out/md-folder/content/new-page.md" > "$out/md-folder-cmd.log" 2>&1
grep -qF '"module":"NewPage"' "$out/md-folder-cmd.log" || bad "md-folder-cmd: --parts has not the module NewPage" md-folder-cmd
printf 'x\n' | timeout 60 "$boink" emit --app="$out/md-folder/app.roc" --roc="$roc" --stdin --no-build "$out/md-folder/other/Intro.md" > "$out/md-folder-cmd.log" 2>&1
[ $? = 4 ] || bad "md-folder-cmd: other/Intro.md is claimed" md-folder-cmd
timeout 60 "$boink" check --roc="$roc" --no-plugins "$out/md-folder/app.roc" > "$out/md-folder-cmd.log" 2>&1
expect md-folder-cmd $? "Intro.md: the plugin" "content/boink/page.md: the plugin \`markdown\` claims this file" "content/web/getting-started.md: the plugin"

folder_copy md-folder-report
sed -i 's/{n \* 2}/{n * "x"}/' "$out/md-folder-report/content/boink/page.md"
check md-folder-report
expect md-folder-report $? "$out/md-folder-report/content/boink/page.md:25:45"

# One module name for two files: the message names both.
folder_copy md-folder-clash
d=$out/md-folder-clash
for c in "content/web/getting_started.md" "WebGettingStarted.boink" "WebGettingStarted.roc" "WebGettingStarted.md"; do
	printf '<p>x</p>\n' > "$d/$c"
	check md-folder-clash
	rc=$?
	rm "$d/$c"
	if [ $rc = 0 ] || ! grep -F 'both make the module `WebGettingStarted`: rename one of them' "$out/md-folder-clash.log" | grep -F "$d/$c" | grep -qF "$d/content/web/getting-started.md"; then
		bad "md-folder-clash: $c is not an error that names both files" md-folder-clash
	fi
done
if check md-folder-clash; then say "md-folder-clash ok"; else bad "md-folder-clash: the check fails with no clash" md-folder-clash; fi

folder_copy md-folder-bad
d=$out/md-folder-bad
printf 'x\n' > "$d/content/2024.md"
ln -s /etc/hostname "$d/content/web/out.md"
check md-folder-bad
expect md-folder-bad $? "$d/content/2024.md: the module name is made from the path in \`content\`" "$d/content/web/out.md is a link that leaves the app directory"
sed -i 's|folder: "content"|folder: "../x"|' "$d/Build.roc"
check md-folder-bad
expect md-folder-bad $? 'The plugin `markdown` names the folder `../x`'
sed -i 's|folder: "../x"|folder: "none"|' "$d/Build.roc"
check md-folder-bad
expect md-folder-bad $? "$d/none is not a directory"

# mmd: plugins/markdown draws the `mermaid` blocks of Diagrams.md, one of each kind, as
# inline SVG; labels with `{`, `<`, `"` and `&` are text; other blocks stay code, among them
# a `text` block with Mermaid source.
mmd_copy() { # CASE: the md case with Diagrams.md after Page.md
	md_copy "$1"
	cat tests/plugin/markdown/Diagrams.md >> "$out/$1/Page.md"
}
mmd_copy mmd
page=$out/mmd/.boink/app/Page.boink
if ! build mmd || [ ! -s "$out/mmd.wasm" ]; then
	bad "mmd: boink build failed" mmd
elif [ "$(grep -c '^<svg viewBox=' "$page")" != 9 ] || [ "$(grep -c '^<figure class="mermaid" style="margin: 1em 0">$' "$page")" != 9 ]; then
	bad "mmd: Page.boink has not 9 diagrams" mmd
elif ! grep -qF 'aria-label="Sign in"' "$page" || ! grep -qF '<desc>How a user signs in.</desc>' "$page" || ! grep -qF 'aria-label="State diagram"' "$page"; then
	bad "mmd: no name or description of a diagram" mmd
elif ! grep -qF '>&#123;a&#125; &lt; b &amp; &quot;c&quot;</text>' "$page" || ! grep -qF '>&#123;hi&#125; &lt; &amp; &quot;you&quot;</text>' "$page"; then
	bad "mmd: a label is not escaped" mmd
elif grep -qE ' id="|<style|<marker' <(sed -n '/<figure class="mermaid"/,/<\/figure>/p' "$page"); then
	bad "mmd: an id, a style or a marker in a diagram" mmd
elif ! grep -qF 'style="--mermaid:themed;fill:var(--mermaid-node,#ffffff);stroke:var(--mermaid-border,#28253d)"' "$page" || ! grep -qF 'fill:var(--mermaid-text,#28253d)' "$page"; then
	bad "mmd: no theme colors in a diagram" mmd
elif ! grep -qF 'aria-label="Cups sold"' "$page" || ! grep -qF 'aria-label="Pie chart: Pets"' "$page" || ! grep -qF 'aria-label="Gantt chart"' "$page" || ! grep -qF 'aria-label="Timeline: Flights"' "$page"; then
	bad "mmd: no name of a chart" mmd
elif ! grep -qF '>&#123;a&#125; &lt; b</text>' "$page" || ! grep -qF '>c &amp; d</text>' "$page" || ! grep -qF '>Vostok 1</text>' "$page"; then
	bad "mmd: no label of a chart, or it is not escaped" mmd
elif ! grep -qF 'var(--mermaid-series-1,#1b8eec)' "$page" || ! grep -qF 'var(--mermaid-series-2,#e55616)' "$page"; then
	bad "mmd: no series colors in a chart" mmd
elif ! grep -qF '<pre><code class="language-text">flowchart LR' "$page" || ! grep -qF '<pre><code class="language-roc">x = &#123; a: 1 &#125;' "$page"; then
	bad "mmd: another code block changed" mmd
else
	say "mmd ok (9 diagrams, escaped labels, theme and series colors, other code blocks as before)"
fi
# Parallel edges: with an optimized runner the draw of this flowchart ends in a segfault on
# Roc nightly 12-16, so boink builds the plugin's runner with --opt=dev (runner.zig `runnerOpt`).
mmd_copy mmd-edges
{
	printf '\n```mermaid\nflowchart TD\n'
	for i in 0 1 2 3; do printf '  a%s-->b%s\n  a%s-->b%s\n' $i $i $i $i; done
	printf '```\n'
} >> "$out/mmd-edges/Page.md"
if ! check mmd-edges || [ "$(grep -c '^<svg viewBox=' "$out/mmd-edges/.boink/app/Page.boink")" != 10 ]; then
	bad "mmd-edges: the flowchart with parallel edges did not draw" mmd-edges
else
	say "mmd-edges ok"
fi
# A syntax error of a flowchart and of a chart, and an unsupported kind, are the plugin's error MERMAID at the line.
mmd_copy mmd-syntax
line=$(($(wc -l < "$out/mmd-syntax/Page.md") + 5))
printf '\n```mermaid\nflowchart TD\n  A --> B\n  C[unfinished\n```\n' >> "$out/mmd-syntax/Page.md"
check mmd-syntax
expect mmd-syntax $? "── ● MERMAID ── $out/mmd-syntax/Page.md:$line:3" "not valid in this diagram"
mmd_copy mmd-chart
line=$(($(wc -l < "$out/mmd-chart/Page.md") + 5))
printf '\n```mermaid\npie\n  "Cats" : 3\n  "Dogs" : many\n```\n' >> "$out/mmd-chart/Page.md"
check mmd-chart
expect mmd-chart $? "── ● MERMAID ── $out/mmd-chart/Page.md:$line:3" "is not a number"
mmd_copy mmd-kind
line=$(($(wc -l < "$out/mmd-kind/Page.md") + 3))
printf '\n```mermaid\nmindmap\n  Pets\n```\n' >> "$out/mmd-kind/Page.md"
check mmd-kind
expect mmd-kind $? "── ● MERMAID ── $out/mmd-kind/Page.md:$line:1" "Not supported: diagram type: mindmap."

# md-explain (PL1b): `boink explain --app=` of Page.md in the md copy, each row at Page.md
# through the plugin's map; `--stdin --no-build` (the language server) on a buffer with an
# unclosed hole: the plugin's message at Page.md, and the stage as it was.
cp "$out/md/.boink/app/Page.boink" "$out/md-explain.before"
timeout 60 "$boink" explain --app="$out/md/app.roc" --roc="$roc" "$out/md/Page.md" > "$out/md-explain.log" 2>&1
grep -qx 'Page.md:25:18  hole  text  reads n' "$out/md-explain.log" || bad "md-explain: no row at Page.md:25:18" md-explain
{ cat "$out/md/Page.md"; printf '\nA {broken hole.\n'; } | timeout 60 "$boink" emit --app="$out/md/app.roc" --roc="$roc" --stdin --no-build "$out/md/Page.md" > "$out/md-explain.log" 2>&1
expect md-explain $? "── ● UNCLOSED HOLE ── $out/md/Page.md:46:3"
cmp -s "$out/md-explain.before" "$out/md/.boink/app/Page.boink" || bad "md-explain: --stdin changed the stage" md-explain

# md-parts (PL1c): `emit --stdin --no-build --parts` (the language server) gives the plugin's
# `.boink` text, the same as the stage's, and its map, in one JSON object.
timeout 60 "$boink" emit --app="$out/md/app.roc" --roc="$roc" --stdin --no-build --parts "$out/md/Page.md" < "$out/md/Page.md" > "$out/md-parts.json" 2> "$out/md-parts.err"
python3 - "$out/md-parts.json" "$out/md-explain.before" << 'PY' || bad "md-parts: the JSON is not the plugin's text and map" md-parts
import json, sys
j = json.load(open(sys.argv[1], encoding="utf-8"))
assert j["boink"] == open(sys.argv[2], encoding="utf-8").read()
assert any(l[:1].isdigit() for l in j["map"].splitlines())
PY

# dead: with the good `version`, only the build of the runner is bad.
copy dead
for c in "version:kill -KILL \$\$:version\` gave no version (terminated with signal KILL" "version:exit 0:version\` gave no version (exited" \
	"build:kill -KILL \$\$:(roc printed nothing, terminated with signal KILL" "build:exit 0:(roc printed nothing, exited"; do
	sub=${c%%:*} c=${c#*:}
	printf '#!/bin/sh\nif [ "$1" = %s ]; then %s; fi\nexec "%s" "$@"\n' "$sub" "${c%%:*}" "$(realpath "$roc")" > "$out/dead_roc.sh"
	chmod +x "$out/dead_roc.sh"
	timeout 60 "$boink" check --roc="$out/dead_roc.sh" "$out/dead/app.roc" > "$out/dead.log" 2>&1
	expect dead $? "${c#*:}"
	[ "$(runners dead)" = 0 ] || bad "dead: a runner after a dead $sub" dead
done
# Only the first build of the runner crashes.
printf '#!/bin/sh\nif [ "$1" = build ] && mkdir "%s" 2>/dev/null; then kill -SEGV $$; fi\nexec "%s" "$@"\n' "$(realpath "$out")/dead-once" "$(realpath "$roc")" > "$out/dead_roc.sh"
timeout 300 "$boink" check --roc="$out/dead_roc.sh" "$out/dead/app.roc" > "$out/dead.log" 2>&1
code=$?
if [ $code != 0 ] || [ "$(runners dead)" != 1 ] || ! grep -qF "boink: roc crashed, so boink runs it again with --no-cache. The crash: signal 11 (SIGSEGV)" "$out/dead.log"; then
	bad "dead: no second build of the runner after a crash (exit $code)" dead
else
	say "dead ok (the build of the runner runs again after a crash)"
fi

# golden: the map composed through each plugin, and boink check's report of roc's error
# through each map (the check_map case of tests/boink, through a plugin).
golden() { # NAME FILE
	local g=tests/plugin/golden/$1
	scripts/drop-repeat.sh < "$2" > "$out/golden-$1.got"
	[ -n "${UPDATE_GOLDEN:-}" ] && cp "$out/golden-$1.got" "$g"
	if diff -u "$g" "$out/golden-$1.got" > "$out/golden-$1.diff" 2>&1; then
		say "golden $1 ok"
	else
		say "golden $1: differs"
		sed 's/^/    /' "$out/golden-$1.diff"
		fail=1
	fi
}
golden upper_Page.roc.map "$out/ok/.boink/app/Page.roc.map"
golden exe_Page.roc.map "$out/exe/.boink/app/Page.roc.map"
golden roc_report.txt "$out/roc.log"
golden exe_roc_report.txt "$out/exe-roc.log"
golden md_Page.boink "$out/md/.boink/app/Page.boink"
golden md_Page.roc.map "$out/md/.boink/app/Page.roc.map"
golden md_roc_report.txt "$out/md-roc.log"
golden md_cell_report.txt "$out/md-cell.log"
golden md_boink_report.txt "$out/md-boink.log"
golden md_meta_report.txt "$out/md-meta.log"
golden md_block_report.txt "$out/md-block.log"
golden md_folder_report.txt "$out/md-folder-report.log"

if [ $fail = 0 ]; then say "all cases passed"; else say "FAILED"; fi
exit $fail
