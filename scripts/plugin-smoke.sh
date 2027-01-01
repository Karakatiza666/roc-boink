#!/usr/bin/env bash
# Real plugin builds and static exports on the machine it runs on
# (docs/design/plugin-hosts-design.md 7.2, 11):
# Linux (x64, arm64), macOS (arm64, x64) or Windows x64 in Git Bash. The workflow
# plugin-targets and the section `plugin` of the Mac job of macos.yml run it.
#
#   scripts/plugin-smoke.sh          from any directory; output in build/plugin-smoke/
#
# | Variable       | Meaning                                                               |
# |----------------|-----------------------------------------------------------------------|
# | ZIG, ROC       | the tools (default tools/zig/zig, tools/roc/roc; .exe on Windows)     |
# | BOINK          | a built boink. Empty: build it here                                   |
# | BANNER         | the built tests/plugin/exe/banner.zig. Empty: build it here           |
# | SMOKE_PREBUILT | 1: the web, plugin and export hosts are there. Always 1 on Windows,   |
# |                | where build.zig cannot make them: copy them from a Linux build        |
# | SMOKE_REF      | build/plugin-smoke/pages.txt of another machine: the same bytes       |
#
# Each case is a copy of examples/plugin, examples/docs_md or an app of tests/boink in
# build/plugin-smoke/.
#
# | Case     | What                                  | Expected                                            |
# |----------|---------------------------------------|-----------------------------------------------------|
# | ok       | a Roc plugin (examples/plugin)        | the wasm; one runner of this target; the map golden |
# | reuse    | the same again                        | the runner is not built again                       |
# | docs     | examples/docs_md                      | the wasm; pages.txt has its pages                   |
# | export   | the export program of export_build    | the replies are routes.txt; a crash ends with 3     |
# | site     | site_export/app (`.export`)           | its HTML files, also added to pages.txt             |
# | names    | the same, URLs that differ in case    | EXPORT PAGE and no site, on each system             |
# | same     | pages.txt and SMOKE_REF               | the same bytes                                      |
# | crlf     | Build.roc with CRLF line ends         | the wasm                                            |
# | deep-dir | an app directory of over 200 bytes    | the wasm                                            |
# | exe      | an Exe plugin (banner.zig)            | its pin, the wasm, its line                         |
# | refuse   | a plugin package imports outside it   | PLUGIN PATH; no runner                              |
# | folder   | a plugin names the folder `../x`      | refused                                             |
# | crash    | a plugin that crashes                 | PLUGIN CRASH at the file                            |
# | spin     | a plugin that loops                   | PLUGIN LIMIT; no runner process is left             |
# | memory   | a plugin over the memory cap          | PLUGIN LIMIT                                        |
# | deep     | 100,000 calls deep (over 1 MiB)       | passes                                              |
# | overflow | 4,000,000 calls deep (over 8 MiB)     | PLUGIN CRASH                                        |
# | rosetta  | on arm64 macOS, the x64mac runner     | it answers `configure` (only links with no Rosetta) |
#
# Every wait has a deadline. All paths that boink gets are relative to the repository root.
set -u
cd "$(dirname "$0")/.." || exit 1
root=$PWD

exe=; win=
case "$(uname -s)" in MINGW* | MSYS* | CYGWIN*) exe=.exe; win=1 ;; esac
case "$(uname -s)-$(uname -m)" in
Linux-x86_64) target=x64musl ;;
Linux-aarch64 | Linux-arm64) target=arm64musl ;;
Darwin-arm64) target=arm64mac ;;
Darwin-x86_64) target=x64mac ;;
MINGW*-x86_64 | MSYS*-x86_64 | CYGWIN*-x86_64) target=x64win ;;
*) echo "plugin-smoke: no plugin host for $(uname -s) $(uname -m)"; exit 1 ;;
esac
# A path for a native program: C:/... under Git Bash.
nat() { if [ -n "$win" ]; then cygpath -m "$1"; else echo "$1"; fi; }
zig=${ZIG:-$root/tools/zig/zig$exe}
roc=$(nat "${ROC:-$root/tools/roc/roc$exe}")
out=build/plugin-smoke
fail=0
say() { echo "plugin-smoke: $*"; }
bad() {
	say "FAIL $1: $2"
	[ -f "$out/$1.log" ] && sed 's/^/    /' "$out/$1.log"
	fail=1
}
# limit SECONDS CMD...: macOS has no timeout(1): perl's alarm.
limit() {
	if command -v timeout > /dev/null 2>&1; then timeout "$@"; else perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$@"; fi
}
# ended RC: the exit status of a command, and whether the time limit stopped it (timeout(1): 124, alarm: 142).
ended() {
	case $1 in 124 | 142) echo "exit $1: the time limit stopped it" ;; *) echo "exit $1" ;; esac
}
rm -rf "$out"
mkdir -p "$out"

say "target $target"
if [ -z "$win" ] && [ "${SMOKE_PREBUILT:-}" != 1 ]; then
	limit 580 "$zig" build host plugin-host export-host || { say "FAIL: zig build host plugin-host export-host"; exit 1; }
fi
for f in "platforms/plugin/targets/$target/libhost.a" "platforms/web/targets/export/$target/libhost.a" platforms/web/targets/wasm32/host.wasm; do
	[ -f "$f" ] || { say "FAIL: no $f"; exit 1; }
done
boink=${BOINK:-}
if [ -z "$boink" ]; then
	limit 580 "$zig" build --build-file zig/boink/build.zig --prefix "$(nat "$root/$out/tool")" || { say "FAIL: boink did not build"; exit 1; }
	boink=$out/tool/bin/boink$exe
fi
[ -f "$boink" ] || { say "FAIL: no boink at $boink"; exit 1; }
chmod +x "$boink"
banner=${BANNER:-}
if [ -z "$banner" ]; then
	limit 300 "$zig" build-exe -O ReleaseSafe -femit-bin="$out/banner$exe" tests/plugin/exe/banner.zig || { say "FAIL: banner.zig did not build"; exit 1; }
	banner=$out/banner$exe
fi
[ -f "$banner" ] || { say "FAIL: no banner at $banner"; exit 1; }

# copy CASE [SRC [DIR]]: a fresh copy of the directory SRC (default examples/plugin) in DIR
# (default build/plugin-smoke/CASE). Each path of a header from a file to the root (as
# `"../../` in examples/plugin) is the path from its copy to the root.
copy() {
	python3 -I - "${2:-examples/plugin}" "${3:-$out/$1}" <<'PY'
import os, shutil, sys
src, dst = sys.argv[1:]
shutil.copytree(src, dst, ignore=shutil.ignore_patterns(".boink"))
for d, _, names in os.walk(dst):
    old = os.path.relpath(".", os.path.join(src, os.path.relpath(d, dst))).replace("\\", "/")
    new = os.path.relpath(".", d).replace("\\", "/")
    for n in names:
        if n.endswith(".roc"):
            p = os.path.join(d, n)
            s = open(p, encoding="utf-8", newline="").read()
            open(p, "w", encoding="utf-8", newline="").write(s.replace('"' + old + "/", '"' + new + "/"))
PY
}
# sub FILE OLD NEW: replace the text OLD, which must be there.
sub() {
	python3 -I -c '
import sys
p, old, new = sys.argv[1:]
s = open(p, encoding="utf-8", newline="").read()
if old not in s:
    sys.exit(f"plugin-smoke: {p} has no {old!r}")
open(p, "w", encoding="utf-8", newline="").write(s.replace(old, new))
' "$1" "$2" "$3" || fail=1
}

# build CASE [DIR]: boink build of the copy to wasm (the check platform).
build() {
	limit 400 "$boink" build --roc="$roc" --opt=dev --target=wasm32 --wasm-stack-size=1048576 \
		--output="$out/$1.wasm" "${2:-$out/$1}/app.roc" > "$out/$1.log" 2>&1
}
check() {
	limit 400 "$boink" check --roc="$roc" "$out/$1/app.roc" > "$out/$1.log" 2>&1
}
# built CASE [DIR]: build, and the wasm is there.
built() { build "$@" && [ -s "$out/$1.wasm" ]; }
# expect CASE STATUS TEXT...: the case failed, and its log has each TEXT.
expect() {
	local c=$1 rc=$2 t
	shift 2
	[ "$rc" != 0 ] || { bad "$c" "boink passed; it must fail"; return; }
	for t in "$@"; do
		grep -qF -- "$t" "$out/$c.log" || { bad "$c" "no \"$t\" in the output"; return; }
	done
	say "ok $c"
}
runner_of() { find "$1/.boink/app/runner" -type f -name "runner$exe" 2> /dev/null; }
runners() { runner_of "$1" | grep -c .; }
mtime() { python3 -I -c 'import os, sys; s = os.stat(sys.argv[1]); print(s.st_mtime_ns)' "$1"; }

# ok, reuse: a Roc plugin.
copy ok
if ! built ok; then
	bad ok "boink build failed"
elif [ "$(runners "$out/ok")" != 1 ]; then
	bad ok "not one runner$exe in the store"
else
	runner=$(runner_of "$out/ok")
	if ! bash scripts/plugin-cross.sh --check "$target" "$runner"; then
		bad ok "the runner is not a runner of $target"
	elif ! diff -u tests/plugin/golden/upper_Page.roc.map "$out/ok/.boink/app/Page.roc.map"; then
		bad ok "Page.roc.map is not the golden"
	elif ! grep -qF '<!-- MADE BY UPPER -->' "$out/ok/.boink/app/Page.boink"; then
		bad ok "Page.boink has no plugin output"
	else
		say "ok ok"
	fi
	stamp=$(mtime "$runner")
	if ! built ok; then
		bad ok "the second boink build failed"
	elif [ "$(runners "$out/ok")" != 1 ] || [ "$(mtime "$runner")" != "$stamp" ]; then
		bad ok "the second build did not use the runner again"
	else
		say "ok reuse"
	fi
fi

# docs: markdown, with a diagram. The pages are the same bytes on each system.
copy docs examples/docs_md
if ! built docs; then
	bad docs "boink build of examples/docs_md failed"
else
	# The plugin outputs and their maps, in one text.
	python3 -I - "$out/docs/.boink/app" "$out/pages.txt" <<'PY'
import os, sys
app, to = sys.argv[1:]
with open(to, "wb") as out:
    for n in sorted(os.listdir(app)):
        if n.endswith((".boink", ".roc.map")):
            out.write(b"==== " + n.encode() + b"\n" + open(os.path.join(app, n), "rb").read() + b"\n")
PY
	if ! grep -qF '<svg viewBox=' "$out/pages.txt" && grep -qF '```mermaid' examples/docs_md/*.md; then
		bad docs "no diagram in the pages"
	else
		say "ok docs ($(grep -c '^==== ' "$out/pages.txt") files)"
	fi
fi

# export: the program that renders the pages, asked as tests/boink/export_build/run.sh asks it.
url() { printf '{"op":"render","url":"%s"}' "$1"; }
ask() { printf '%s\n' "$@" | limit 60 "$out/routes$exe"; }
copy export tests/boink/export_build
if ! limit 400 "$boink" build --export --roc="$roc" --output="$out/routes$exe" "$out/export/app.roc" > "$out/export.log" 2>&1 || [ ! -f "$out/routes$exe" ]; then
	bad export "boink build --export failed"
elif ! bash scripts/plugin-cross.sh --check "$target" "$out/routes$exe"; then
	bad export "the program is not a program of $target"
elif ! ask '{"op":"pages"}' "$(url /)" "$(url /docs/intro)" "$(url /docs/a%20b%2F%C3%BC)" "$(url /members)" "$(url /slow)" "$(url /crash/5)" "$(url /no/page)" '{"op":"not_found","url":"/404"}' \
	'{"op":"nope"}' 'nope' '{"op":"render"}' > "$out/routes.got"; then
	bad export "the program failed"
elif ! diff -u tests/boink/export_build/routes.txt "$out/routes.got"; then
	bad export "the replies are not routes.txt"
else
	ask "$(url /crash/0)" > "$out/crash.got"
	rc=$?
	if [ $rc != 3 ] || ! grep -qF '"crash":' "$out/crash.got"; then
		bad export "a crash: exit $rc and $(cat "$out/crash.got")"
	else
		say "ok export"
	fi
fi

# site: `boink build` of an app with `.export` builds the export program and asks it for each page.
copy site tests/boink/site_export/app
limit 580 "$boink" build --roc="$roc" "$out/site/app.roc" > "$out/site.log" 2>&1
rc=$?
if [ $rc != 0 ]; then
	bad site "boink build failed ($(ended $rc))"
elif ! grep -qF '5 pages rendered' "$out/site.log" || ! grep -qF '<title>Intro &amp; &lt;start&gt;</title>' "$out/site/dist/docs/intro.html"; then
	bad site "the pages are not rendered"
else
	# The HTML files, the hashes of the names as HASH.
	python3 -I - "$out/site/dist" "$out/pages.txt" <<'PY'
import os, re, sys
dist, to = sys.argv[1:]
files = sorted(os.path.relpath(os.path.join(d, n), dist).replace("\\", "/") for d, _, names in os.walk(dist) for n in names if n.endswith(".html"))
with open(to, "ab") as out:
    for n in files:
        text = open(os.path.join(dist, n), "rb").read()
        out.write(b"==== " + n.encode() + b"\n" + re.sub(rb"\.[0-9a-f]{8}\.", b".HASH.", text) + b"\n")
PY
	say "ok site"
fi

# names: the export refuses on each system what one of them cannot hold.
copy names tests/boink/site_export/app
sed -i.orig 's/^pages = .*/pages = [{ slug: "intro" }, { slug: "Intro" }, { slug: "nul" }]/' "$out/names/routes/docs/[slug]/Page.boink"
# BSD sed wants a backup name, and `routes/` takes no other file.
rm "$out/names/routes/docs/[slug]/Page.boink.orig"
limit 580 "$boink" build --roc="$roc" "$out/names/app.roc" > "$out/names.log" 2>&1
rc=$?
if [ $rc = 0 ]; then
	bad names "boink build passed"
elif [ $rc != 1 ]; then
	bad names "boink build did not end with exit 1 ($(ended $rc))"
elif ! grep -qF 'differs only in case' "$out/names.log" || ! grep -qF 'NUL is the name of a device' "$out/names.log" || [ -e "$out/names/dist" ]; then
	bad names "not the two messages, or a site was written"
else
	say "ok names"
fi

if [ -n "${SMOKE_REF:-}" ]; then
	if diff -u "$SMOKE_REF" "$out/pages.txt"; then say "ok same (equal to $SMOKE_REF)"; else bad same "the pages differ from $SMOKE_REF"; fi
fi

copy crlf
python3 -I -c 'import sys; p = sys.argv[1]; d = open(p, "rb").read().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n"); open(p, "wb").write(d)' "$out/crlf/Build.roc"
if built crlf; then say "ok crlf"; else bad crlf "boink build failed"; fi

seg=a_directory_with_a_long_name_for_the_path_limit_of_windows
deep_dir=$out/deep-dir/$seg/$seg/$seg
copy deep-dir examples/plugin "$deep_dir"
if built deep-dir "$deep_dir"; then say "ok deep-dir (${#deep_dir} bytes from the root)"; else bad deep-dir "boink build failed in $deep_dir"; fi

# exe: an Exe plugin next to the Roc plugin. Page.up is Page.ex, so the Exe plugin makes
# the module Page.
copy exe
mv "$out/exe/Page.up" "$out/exe/Page.ex"
cp "$banner" "$out/exe/banner$exe"
chmod +x "$out/exe/banner$exe"
sub "$out/exe/Build.roc" 'BoinkPlugin.use(Upper.plugin, { prefix: "made by upper", strict: Bool.True }),' \
	'BoinkPlugin.use(Upper.plugin, { prefix: "made by upper", strict: Bool.True }),
		Exe({ name: "banner", path: "banner'"$exe"'", sha256: "", options: [Str("banner", "made by exe")] }),'
if ! limit 400 "$boink" plugin pin "$out/exe/app.roc" > "$out/exe.log" 2>&1; then
	bad exe "boink plugin pin failed"
elif ! built exe; then
	bad exe "boink build failed"
elif ! grep -qF '<!-- made by exe -->' "$out/exe/.boink/app/Page.boink"; then
	bad exe "Page.boink has no output of the Exe plugin"
else
	say "ok exe"
fi

# refuse: the path rule of the runner's sources.
copy refuse
sub "$out/refuse/plugins/upper/Upper.roc" 'import plugin.BoinkPlugin exposing' 'import "../../Page.up" as outside : Str
import plugin.BoinkPlugin exposing'
check refuse
expect refuse $? "PLUGIN PATH" "Upper.roc"
[ "$(runners "$out/refuse")" = 0 ] || bad refuse "a runner was built"

copy folder examples/docs_md
sub "$out/folder/Build.roc" 'holes: Bool.True,' 'holes: Bool.True, folder: "../x",'
check folder
expect folder $? 'names the folder `../x`'

# bad_copy CASE TEXT: the plugin tests/plugin/bad, with the file X.bad of TEXT.
bad_copy() {
	copy "$1"
	local up
	up=$(python3 -I -c 'import os, sys; print(os.path.relpath(".", sys.argv[1]).replace("\\", "/"))' "$out/$1")
	sub "$out/$1/Build.roc" 'upper: "plugins/upper/main.roc",' "bad: \"$up/tests/plugin/bad/main.roc\","
	sub "$out/$1/Build.roc" 'import upper.Upper' 'import bad.Bad'
	sub "$out/$1/Build.roc" 'BoinkPlugin.use(Upper.plugin, { prefix: "made by upper", strict: Bool.True }),' 'BoinkPlugin.use(Bad.plugin, {}),'
	rm "$out/$1/Page.up"
	sub "$out/$1/app.roc" 'import Page' ''
	sub "$out/$1/app.roc" 'Page.' 'X.'
	printf '%s\n' "$2" > "$out/$1/X.bad"
}
bad_copy crash crash
check crash
expect crash $? "PLUGIN CRASH" "X.bad:1:1" "the bad plugin crashes on purpose"

# A runner process that is still there.
left() {
	if [ -n "$win" ]; then
		tasklist 2> /dev/null | grep -qi '^runner\.exe'
	else
		pgrep -f "$out/$1/.boink" > /dev/null
	fi
}
bad_copy spin spin
start=$(date +%s)
BOINK_PLUGIN_TIMEOUT_MS=1500 check spin
rc=$?
took=$(($(date +%s) - start))
expect spin $rc "PLUGIN LIMIT" "X.bad:1:1" "within 1500 ms"
# The time has the build of the runner in it.
[ $took -lt 300 ] || bad spin "boink took $took s"
! left spin || bad spin "a runner process is left"

bad_copy memory memory
check memory
expect memory $? "PLUGIN LIMIT" "X.bad:1:1" "the memory limit"

# The stack is 8 MiB, or a larger soft `ulimit -s` (design 4.3): set it where it can be.
[ -n "$win" ] || ulimit -S -s 8192 2> /dev/null || say "ulimit -s stays $(ulimit -s)"
bad_copy deep 'deep 100000'
# The app cannot use the answer `<p>N</p>` as X, so only the plugin's output counts.
check deep
if grep -q '<p>[0-9]*</p>' "$out/deep/.boink/app/X.boink" 2> /dev/null; then
	say "ok deep"
else
	bad deep "the plugin did not answer 100,000 calls deep"
fi
bad_copy overflow 'deep 4000000'
check overflow
expect overflow $? "PLUGIN CRASH" "X.bad:1:1"

# rosetta: the x64mac runner on Apple silicon.
if [ "$target" = arm64mac ]; then
	r=$out/rosetta
	mkdir -p "$r"
	if ! limit 400 "$roc" build --specialize=yes --opt=speed --target=x64mac --output="$r/runner" examples/plugin/Build.roc > "$out/rosetta.log" 2>&1; then
		bad rosetta "roc build for x64mac failed"
	elif ! bash scripts/plugin-cross.sh --check x64mac "$r/runner"; then
		bad rosetta "not a runner of x64mac"
	elif ! arch -x86_64 /usr/bin/true 2> /dev/null; then
		say "ok rosetta (x64mac links; no Rosetta, so it did not run)"
	elif printf '{"op":"configure","boink":"smoke","schema":"","host":"","dev":false}\n' | limit 60 arch -x86_64 "$r/runner" > "$out/rosetta.log" 2>&1 && grep -qF '"ok":true' "$out/rosetta.log"; then
		say "ok rosetta"
	else
		bad rosetta "the x64mac runner did not answer configure"
	fi
fi

if [ $fail = 0 ]; then say "PASS ($target)"; else say "FAILED ($target)"; fi
exit $fail
