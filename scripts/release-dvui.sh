#!/usr/bin/env bash
# The DVUI desktop platform and its vocabulary package as release bundles (REL3 R2):
#
# | Bundle                  | Kind     | From              | Holds                                            |
# |-------------------------|----------|-------------------|--------------------------------------------------|
# | roc-boink-dvui          | package  | packages/dvui     | the .roc modules (Dvui, Prop, Style, ...), the license files |
# | roc-boink-dvui-platform | platform | platforms/dvui    | the window platform at the root: main.roc (core by its release URL), the modules, targets/x64glibc/ with the window host (libhost.a, libSDL3.a, libaccesskit.a, libunwind.a) and the C runtime files, targets/arm64glibc/ the same without AccessKit (no screen readers); headless/: the headless platform as a whole directory (its main.roc, the modules, the two targets/ with the headless host, no SDL); LICENSE, THIRD_PARTY_NOTICES.md, THIRD_PARTY_LICENSES.md, licenses/ |
#
# An app names one URL: `pf: platform "<roc-boink-dvui-platform URL>"`, with core and
# `dvui: "<roc-boink-dvui URL>"`. `roc build app.roc` makes the window app. `boink build
# --headless app.roc` makes the headless one (a command-line tool: no window, no SDL): boink
# passes `--replace-dep <URL> <roc cache>/<hash>/headless/main.roc` (zig/boink/src/stage.zig).
#
# As a script (from any directory; needs the hosts, `scripts/release-dvui.sh build`):
#   scripts/release-dvui.sh steps
#       the host builds, one command a line (each one capped job: scripts/job.sh heavy).
#   scripts/release-dvui.sh build
#       run each line of `steps` as its own job (scripts/job.sh heavy --peak).
#   scripts/release-dvui.sh VERSION [RELEASE_DIR]
#       after scripts/release.sh VERSION (RELEASE_DIR, default dist/VERSION: its manifest.json
#       and urls.txt give the base URL and core's URL): stage, check and bundle the two, add
#       their rows to manifest.json (kind "package" and "platform") and urls.txt (old rows of
#       the two names are replaced), write header-dvui.roc, and make SHA256SUMS again.
#   scripts/release-dvui.sh check RELEASE_DIR
#       the release as an x86_64 Linux user sees it: check_platform (scripts/release-lib.sh: a
#       fresh HOME and Roc cache filled from a local server of RELEASE_DIR, each bundle by its
#       kind) builds counter under header-dvui.roc; then in that home, apps on the URL: the
#       window builds with plain roc (counter --smoke, stdio --boink-run), the headless builds
#       with `--replace-dep URL <cache>/<hash>/headless/main.roc` (counter --smoke, lines
#       --boink-run; no SDL in them, a fourth of the window build at most), and with BOINK set,
#       counter with `boink build --headless` (the same executable as the build by hand) and a
#       .boink app (examples/dvui/counter) built with boink and run on its script. Prints
#       the sizes (download, expanded, each executable).
#
# The checks of a stage before `roc bundle`: one core (no header of the bundles names a
# package by a path; each main.roc names core by its release URL), each main.roc's target
# files are in the stage (roc bundle checks the root's only), and the license files
# (dvui_license_check: every file of targets/ is covered, glibc's, LLVM's and Boink's texts).
#
# As a function: source scripts/release-lib.sh and this file, then `release_dvui VERSION DIR`.
# DIR is the release directory (scripts/release.sh's: its manifest.json and urls.txt name
# core); the bundles and their rows go there. It uses the caller's `stage` (a work
# directory), `home` (roc's home), `roc`, `die`, and, when core is not in the Roc cache of
# `home` yet, the local server of DIR (`serve_dir`, `serve_port`). Every name this file
# defines starts with `release_dvui` or `dvui_`.

# release_dvui VERSION DIR: stage, check and bundle roc-boink-dvui and roc-boink-dvui-platform
# into DIR, with their rows, header-dvui.roc and SHA256SUMS.
release_dvui() {
	local version=$1 new base core_url core_file pkg pf st
	new=$(cd "$2" && pwd) || die "release_dvui: no release directory $2"
	base=$(python3 -I -c '
import json, sys
m = json.load(open(sys.argv[1]))
if m.get("version") != sys.argv[2]:
    sys.exit("%s is the release %r, not %r" % (sys.argv[1], m.get("version"), sys.argv[2]))
print(m["base_url"].rstrip("/"))
' "$new/manifest.json" "$version") || die "release_dvui: no manifest of $version in $new (scripts/release.sh $version)"
	core_url=$(url_of roc-boink-core "$new") || die "release_dvui: $new/urls.txt has no roc-boink-core"
	core_file=${core_url##*/}
	# roc bundle resolves the platform's packages: core into the Roc cache of $home, from the
	# local server of the release (by its hash, so the release URL need not be live).
	if [ ! -d "$home/.cache/roc/packages/$(dvui_hash "$core_file")" ]; then
		[ -n "${serve_port:-}" ] || die "release_dvui: core is not in the Roc cache of $home and no local server of $new runs (serve_dir)"
		fetch "$home" "$stage" "$core_file" package || die "release_dvui: cannot fetch $core_file from the local server"
	fi

	# The package: packages/dvui (the vocabulary), core by its URL.
	st=$stage/roc-boink-dvui
	rm -rf "$st"
	mkdir -p "$st"
	cp packages/dvui/*.roc "$st/"
	notices "$st"
	replace "$st/main.roc" 'core: "../core/main.roc"' "core: \"$core_url\""
	dvui_one_core "$st" "$core_url" || die "release_dvui: the stage of roc-boink-dvui has a second core"
	pkg=$(bundle roc-boink-dvui)

	# The platform: the window platform at the root, the headless one in headless/.
	st=$stage/roc-boink-dvui-platform
	rm -rf "$st"
	mkdir -p "$st"
	scripts/package-dvui.sh platform "$st" window "$core_url" || die "release_dvui: the window platform's stage"
	scripts/package-dvui.sh platform "$st/headless" headless "$core_url" || die "release_dvui: the headless platform's stage"
	scripts/package-dvui.sh license-files "$st" || die "release_dvui: the license files"
	dvui_one_core "$st" "$core_url" || die "release_dvui: the stage of roc-boink-dvui-platform has a second core"
	dvui_target_files "$st" || die "release_dvui: a target file of the stage is missing"
	dvui_license_check "$st" || die "release_dvui: the license files of the stage"
	stage_template dvui "$st"
	pf=$(bundle roc-boink-dvui-platform)
	echo "[release-dvui] $pkg: $(stat -c %s "$new/$pkg") B; $pf: $(stat -c %s "$new/$pf") B, $(du -sb --apparent-size "$st" | cut -f1) B expanded ($(du -sb --apparent-size "$st/headless" | cut -f1) B of it headless/)" >&2

	dvui_rows "$new" roc-boink-dvui "$pkg" roc-boink-dvui-platform "$pf"
	cat > "$new/header-dvui.roc" <<-ROC
		# An app on the DVUI platform of Boink $version: \`main = App.{ init!, view }\`. \`roc build\`
		# makes the window app; \`boink build --headless\` the headless one (a command-line tool).
		app [Model, main] {
		${DVUI_TAB}pf: platform "$base/$pf",
		${DVUI_TAB}core: "$core_url",
		${DVUI_TAB}dvui: "$base/$pkg",
		${DVUI_TAB}roc: "$(tr -d ' \n' < .roc-version)",
		}
	ROC
	! grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$new/header-dvui.roc" >&2 || die "release_dvui: header-dvui.roc has a path dependency"
	(cd "$new" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum > SHA256SUMS)
}
DVUI_TAB=$'\t'

# dvui_hash FILE: the content hash of a bundle file name (NAME-HASH.tar.zst).
dvui_hash() {
	local h=${1##*-}
	printf '%s\n' "${h%.tar.zst}"
}

# dvui_one_core STAGE CORE_URL: no header of the stage names a package by a path (a second core,
# or a file outside the bundle), and each main.roc names core by CORE_URL.
dvui_one_core() {
	local f bad=0
	while IFS= read -r f; do
		if grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$f" >&2; then
			echo "release-dvui: $f names a package by a path (a bundle has no path dependency; a second core)" >&2
			bad=1
		fi
		case $f in */main.roc) grep -qF "core: \"$2\"," "$f" || { echo "release-dvui: $f does not name core by $2" >&2; bad=1; } ;; esac
	done < <(find "$1" -name '*.roc' | LC_ALL=C sort)
	[ $bad -eq 0 ]
}

# dvui_target_files STAGE: the files of every target's `inputs` of each main.roc of the stage
# (the root's and headless/'s) are in its targets/ directory. roc bundle checks only the root's.
dvui_target_files() {
	python3 -I - "$1" <<'PY'
import os, re, sys
bad = []
for at, _, files in os.walk(sys.argv[1]):
    if "main.roc" not in files:
        continue
    s = open(os.path.join(at, "main.roc")).read()
    d = re.search(r'inputs_dir: "([^"]*)"', s)
    for t, inputs in re.findall(r"^\t\t([a-z0-9]+): \{\n\t\t\tinputs: \[([^\]]*)\]", s, re.M):
        for f in re.findall(r'"([^"]+)"', inputs):
            p = os.path.join(at, d.group(1) if d else "targets/", t, f)
            if not os.path.isfile(p):
                bad.append(f"{os.path.join(at, 'main.roc')}: the {t} input {f} is not in the stage ({p})")
for b in bad:
    print("release-dvui:", b, file=sys.stderr)
sys.exit(1 if bad else 0)
PY
}

# dvui_license_check STAGE: the license files of the platform bundle. LICENSE is the repository's
# (Boink, UPL), THIRD_PARTY_NOTICES.md is there, THIRD_PARTY_LICENSES.md has a section for each
# part and no "license file not found", licenses/ has glibc's, the LGPL's, LLVM's, Zig's and
# Joy's texts, every file of a targets/ directory is one that the licenses cover, and the list of
# the crates of libaccesskit.a is complete (scripts/accesskit-licenses.py --verify: a crate missing
# from THIRD_PARTY_LICENSES.md, or a changed text, fails).
dvui_license_check() {
	python3 -I - "$1" <<'PY'
import fnmatch, os, sys
st = sys.argv[1]
bad = []
def text(p):
    try:
        return open(os.path.join(st, p), encoding="utf-8").read()
    except OSError:
        bad.append(f"no {p}")
        return ""
if text("LICENSE") != open("LICENSE", encoding="utf-8").read():
    bad.append("LICENSE is not the repository's")
text("THIRD_PARTY_NOTICES.md")
lic = text("THIRD_PARTY_LICENSES.md")
if "license file not found" in lic:
    bad.append("THIRD_PARTY_LICENSES.md: a license file was not found at build time")
for f in ["licenses/glibc/LICENSES", "licenses/LGPL-2.1.txt", "licenses/boink/llvm-LICENSE.TXT", "licenses/boink/zig-LICENSE",
          "licenses/boink/musl-COPYRIGHT", "licenses/joy/LICENSE"]:
    if not text(f).strip():
        bad.append(f"{f} is empty")
# The files of a target and the section of THIRD_PARTY_LICENSES.md that covers each.
covers = {
    "libhost.a": ["## DVUI (MIT)", "## Taffy", "## tls-records", "## Zig standard library"],
    "libSDL3.a": ["## SDL 3 (zlib)", "## stb_truetype"],
    "libaccesskit.a": ["## AccessKit", "## AccessKit Rust crates"],
    "libunwind.a": ["## LLVM libunwind"],
    "crt1.o": ["## GNU C Library start files"],
    "libc_nonshared.a": ["## GNU C Library start files"],
    "lib*.so.*": ["## GNU C Library start files"],
}
seen = 0
for at, _, files in os.walk(st):
    if os.path.basename(at) not in ("x64glibc", "arm64glibc"):
        continue
    for f in files:
        seen += 1
        heads = next((h for pat, h in covers.items() if fnmatch.fnmatch(f, pat)), None)
        if heads is None:
            bad.append(f"{os.path.join(at, f)}: no license covers this file (dvui_license_check)")
            continue
        for h in heads:
            if h not in lic:
                bad.append(f"{os.path.join(at, f)}: THIRD_PARTY_LICENSES.md has no section {h!r}")
if "## Roc builtins" not in lic:
    bad.append("THIRD_PARTY_LICENSES.md has no section for the Roc builtins")
if seen == 0:
    bad.append("no targets/<target>/ file in the stage")
for b in sorted(set(bad)):
    print("release-dvui: license:", b, file=sys.stderr)
if bad:
    sys.exit(1)
print(f"[release-dvui] {st}: the license files cover the {seen} target files", file=sys.stderr)
PY
	# Every crate of libaccesskit.a, and Rust's own texts: the list is regenerated and compared.
	python3 -I scripts/accesskit-licenses.py --verify "$1"
}

# dvui_rows DIR NAME FILE...: the rows of the bundles FILE (in DIR) in DIR/urls.txt and
# DIR/manifest.json, as scripts/release.sh writes them (the kind from the staged main.roc).
# Rows of the same names are replaced, and an old bundle file of such a row is removed.
dvui_rows() {
	local dir=$1
	shift
	python3 -I - "$dir" "$stage" "$@" <<'PY' || die "release_dvui: the rows of the DVUI bundles were not written"
import hashlib, json, os, re, sys
dir, stage, *pairs = sys.argv[1:]
new = dict(zip(pairs[0::2], pairs[1::2]))
path = os.path.join(dir, "manifest.json")
man = json.load(open(path))
base = man["base_url"].rstrip("/")
for old in [f for f in man["files"] if f["name"] in new and f["file"] != new[f["name"]]]:
    if os.path.exists(os.path.join(dir, old["file"])):
        os.remove(os.path.join(dir, old["file"]))
man["files"] = [f for f in man["files"] if f["name"] not in new]
lines = [l for l in open(os.path.join(dir, "urls.txt")).read().splitlines() if l.split()[0] not in new]
for name, file in new.items():
    url = f"{base}/{file}"
    lines.append(f"{name} {url}")
    head = re.sub(r"(?m)^\s*#.*\n", "", open(os.path.join(stage, name, "main.roc")).read()).split(None, 1)[0]
    if head not in ("platform", "package"):
        sys.exit(f"{name}: main.roc starts with {head!r}, not platform or package")
    data = open(os.path.join(dir, file), "rb").read()
    man["files"].append({"name": name, "kind": head, "hash": file[len(name) + 1:-len(".tar.zst")], "file": file, "url": url,
                         "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
open(os.path.join(dir, "urls.txt"), "w").write("\n".join(lines) + "\n")
with open(path, "w") as f:
    json.dump(man, f, indent=2)
    f.write("\n")
PY
}

# dvui_prefetch: the dependencies of the plain zig builds, then of the -Ddvui ones (zig_prefetch,
# scripts/release-lib.sh: each retried, in capped jobs of its own).
dvui_prefetch() { zig_prefetch && zig_prefetch -Ddvui; }

# dvui_steps: the prefetch of the dependencies (zig_prefetch: retried, its own capped jobs;
# `build` here and in release-platforms.sh runs it directly, not inside a job), then the host
# builds: the headless host alone, then the window host (with -Ddvui; the headless one is then
# cached).
dvui_steps() {
	echo "scripts/release-dvui.sh prefetch"
	echo "tools/zig/zig build dvui-release"
	echo "tools/zig/zig build dvui-release -Ddvui"
	# Linux arm64, cross-built: both hosts (AccessKit off: no library for it).
	echo "tools/zig/zig build dvui-release -Ddvui -Ddvui-target=aarch64-linux-gnu"
}

# ---------------------------------------------------------------- the check
# dvui_check RELEASE_DIR: see the header. Fails with the number of failed checks.
dvui_check() {
	local rel w home url core_url dvui_url h f fails=0 app exe
	rel=$(cd "$1" && pwd) || die "check: no release directory $1"
	w=$ROOT/.tmp/release-dvui/check
	rm -rf "$w"
	mkdir -p "$w/app" "$w/bin"
	home=$w/home
	url=$(url_of roc-boink-dvui-platform "$rel") || die "$rel/urls.txt has no roc-boink-dvui-platform"
	core_url=$(url_of roc-boink-core "$rel") || die "$rel/urls.txt has no roc-boink-core"
	dvui_url=$(url_of roc-boink-dvui "$rel") || die "$rel/urls.txt has no roc-boink-dvui"
	f=${url##*/}
	h=$(dvui_hash "$f")
	bad() { echo "[release-dvui] FAIL: $*"; fails=$((fails + 1)); }
	# The apps under header-dvui.roc: their bodies after the header (the examples' imports of
	# `dvui` and `core` stay as they are).
	for app in counter stdio lines; do
		{ cat "$rel/header-dvui.roc"; sed '1,/^}$/d' "examples/dvui/${app}_l3/$app.roc"; } > "$w/app/$app.roc"
	done
	mkdir -p "$w/app/tpl"
	cp examples/dvui/counter/Counter.boink examples/dvui/counter/counter.txt "$w/app/tpl/"
	{ cat "$rel/header-dvui.roc"; sed '1,/^}$/d' examples/dvui/counter/app.roc; } > "$w/app/tpl/app.roc"
	# check_platform (release-lib.sh): a local server of the release, an empty home, every bundle
	# fetched by its kind, then `roc build` of counter, which names the release URLs.
	check_platform "$home" "$w/serve" "$rel" roc-boink-dvui-platform "$w/app/counter.roc" || die "check_platform of roc-boink-dvui-platform"
	echo "[release-dvui] check_platform built counter (header-dvui.roc) on the URL from a fresh Roc cache"
	echo "[release-dvui] size: $f: $(stat -c %s "$rel/$f") B download, $(du -sb --apparent-size "$home/.cache/roc/packages/$h" | cut -f1) B expanded in the Roc cache; ${dvui_url##*/}: $(stat -c %s "$rel/${dvui_url##*/}") B"
	[ -f "$home/.cache/roc/packages/$h/headless/main.roc" ] || bad "the bundle has no headless/main.roc"
	ln -sf "$roc" "$w/bin/roc"
	local -a renv=(env -i PATH="$w/bin:/usr/bin:/bin" HOME="$home" XDG_CACHE_HOME="$home/.cache" TMPDIR="$TMPDIR")
	local -a hl=(env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS)
	local headless=$home/.cache/roc/packages/$h/headless/main.roc
	# The builds: plain roc (window), roc with the replacement by hand (headless), boink build
	# --headless (headless), boink build of the .boink app (window).
	for app in counter stdio; do
		if (cd "$w/app" && "${renv[@]}" roc build $ROC_LOWER --opt=speed --output="$w/$app.window" "$app.roc" > "$w/$app.window.log" 2>&1) && [ -x "$w/$app.window" ]; then :; else
			bad "roc build $app.roc (window)"
			tail -15 "$w/$app.window.log"
		fi
	done
	for app in counter lines; do
		if (cd "$w/app" && "${renv[@]}" roc build $ROC_LOWER --opt=speed --replace-dep "$url" "$headless" --output="$w/$app.headless" "$app.roc" > "$w/$app.headless.log" 2>&1) && [ -x "$w/$app.headless" ]; then :; else
			bad "roc build --replace-dep $app.roc (headless)"
			tail -15 "$w/$app.headless.log"
		fi
	done
	# Linux arm64: the same builds link for arm64glibc (nothing here can run them).
	for app in counter.window counter.headless; do
		local dep=()
		[ "${app#counter.}" = window ] || dep=(--replace-dep "$url" "$headless")
		exe=$w/$app.arm64
		if (cd "$w/app" && "${renv[@]}" roc build $ROC_LOWER --opt=speed --target=arm64glibc "${dep[@]}" --output="$exe" counter.roc > "$exe.log" 2>&1) && [ -x "$exe" ]; then
			readelf -h "$exe" | grep -q 'Machine:.*AArch64' || bad "$app.arm64 is not an AArch64 executable"
			if [ "${app#counter.}" = window ]; then
				dvui_has_sdl "$exe" || bad "$app.arm64 has no SDL inside"
			else
				! dvui_has_sdl "$exe" || bad "$app.arm64 (headless) has SDL inside"
			fi
			echo "[release-dvui] $app for arm64glibc: links ($(stat -c %s "$exe") B, not run)"
		else
			bad "roc build --target=arm64glibc counter.roc ($app)"
			tail -15 "$exe.log"
		fi
	done
	if [ -n "${BOINK:-}" ]; then
		if (cd "$w/app" && "${renv[@]}" "$BOINK" build --roc=roc --opt=speed --headless --output="$w/counter.boink-headless" counter.roc > "$w/counter.boink-headless.log" 2>&1) && [ -x "$w/counter.boink-headless" ]; then :; else
			bad "boink build --headless counter.roc"
			tail -15 "$w/counter.boink-headless.log"
		fi
		# boink reads the DVUI target from the URL (stage.zig `urlPlatform`).
		if (cd "$w/app/tpl" && "${renv[@]}" "$BOINK" build --roc=roc --opt=speed --output="$w/tpl-counter.window" app.roc > "$w/tpl-counter.window.log" 2>&1) && [ -x "$w/tpl-counter.window" ]; then :; else
			bad "boink build of examples/dvui/counter (window)"
			tail -15 "$w/tpl-counter.window.log"
		fi
	else
		echo "[release-dvui] skip: boink build --headless and the .boink app (set BOINK to a boink)"
	fi
	# The runs, headless (no display, no D-Bus session).
	for exe in counter.window counter.headless counter.boink-headless; do
		[ -x "$w/$exe" ] || continue
		if (cd / && "${hl[@]}" timeout 30 "$w/$exe" --smoke > "$w/$exe.ops" 2> "$w/$exe.err") && grep -q '^live 0$' "$w/$exe.ops"; then
			echo "[release-dvui] $exe --smoke: template ops, live 0"
		else
			bad "$exe --smoke"
			tail -5 "$w/$exe.ops" "$w/$exe.err"
		fi
	done
	if [ -x "$w/counter.window" ] && [ -x "$w/counter.headless" ] && ! cmp -s "$w/counter.window.ops" "$w/counter.headless.ops"; then
		bad "counter --smoke: the window and the headless builds print other ops"
	fi
	if [ -x "$w/stdio.window" ]; then
		local got code
		got=$(printf 'one\ntwo\n' | "${hl[@]}" BOINK_CHECK=1 BOINK_LOG=0 timeout 30 "$w/stdio.window" --boink-run 2> "$w/stdio.err") && code=0 || code=$?
		if [ "$code" -ne 0 ] || [ "$got" != "$(printf 'ONE\nTWO')" ] || ! grep -q 'exit check: code 0, live 0' "$w/stdio.err"; then
			bad "stdio --boink-run (window build): exit $code, output: $got"
			cat "$w/stdio.err"
		else
			echo "[release-dvui] stdio --boink-run (window build, no window): output and exit check pass"
		fi
	fi
	if [ -x "$w/lines.headless" ]; then
		if "${hl[@]}" BOINK_CHECK=1 BOINK_LOG=0 timeout 30 "$w/lines.headless" --boink-run < /dev/null > "$w/lines.out" 2> "$w/lines.err" && [ ! -s "$w/lines.out" ]; then
			echo "[release-dvui] lines --boink-run (headless build, empty input): exit 0"
		else
			bad "lines --boink-run (headless build)"
			cat "$w/lines.err"
		fi
	fi
	if [ -x "$w/tpl-counter.window" ]; then
		if (cd "$w/app/tpl" && "${hl[@]}" timeout 60 "$w/tpl-counter.window" --boink-test counter.txt > "$w/tpl-counter.out" 2>&1); then
			echo "[release-dvui] tpl-counter (boink build, window build): its script passes"
		else
			bad "tpl-counter --boink-test counter.txt"
			tail -12 "$w/tpl-counter.out"
		fi
	fi
	# Window against headless: SDL inside the one, not in the other; no debug info; sizes.
	for exe in counter.window stdio.window tpl-counter.window; do
		[ -x "$w/$exe" ] || continue
		dvui_has_sdl "$w/$exe" || bad "$exe has no SDL inside"
	done
	for exe in counter.headless lines.headless counter.boink-headless; do
		[ -x "$w/$exe" ] || continue
		! dvui_has_sdl "$w/$exe" || bad "$exe (headless) has SDL inside"
	done
	for exe in "$w"/*.window "$w"/*.headless "$w"/*.boink-headless; do
		[ -x "$exe" ] || continue
		local dsize
		dsize=$(readelf -S -W "$exe" | awk '$2 == ".debug_info" { print $6 }')
		if [ -n "$dsize" ] && [ "$((16#$dsize))" -ne 0 ]; then bad "${exe##*/} has debug info ($((16#$dsize)) B)"; fi
		strip -o "$exe.stripped" "$exe"
		echo "[release-dvui] size: ${exe##*/}: $(stat -c %s "$exe") B ($(stat -c %s "$exe.stripped") B stripped)"
	done
	local hs ws
	for exe in counter.headless counter.boink-headless; do
		[ -f "$w/$exe.stripped" ] && [ -f "$w/counter.window.stripped" ] || continue
		hs=$(stat -c %s "$w/$exe.stripped")
		ws=$(stat -c %s "$w/counter.window.stripped")
		# The headless host has no SDL, DVUI or AccessKit: a fourth of the window build at most.
		[ $((hs * 4)) -le "$ws" ] || bad "$exe: $hs B stripped, not a fourth of the window build's $ws B"
	done
	if [ -f "$w/counter.boink-headless.stripped" ] && [ -f "$w/counter.headless.stripped" ] && ! cmp -s "$w/counter.boink-headless.stripped" "$w/counter.headless.stripped"; then
		bad "boink build --headless is not the build with the replacement by hand"
	fi
	[ $fails -eq 0 ] || { echo "[release-dvui] $fails check(s) failed"; return 1; }
	echo "[release-dvui] check: all passed"
}

# dvui_has_sdl EXE: SDL's code is in the executable (its window functions' names: SDL keeps
# them as strings for its dynamic API table, also in a stripped build).
dvui_has_sdl() { grep -aq 'SDL_CreateWindow' "$1"; }

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	. "$(dirname "$0")/roc-env.sh"
	set -euo pipefail
	shopt -s inherit_errexit
	ROOT=$(cd "$(dirname "$0")/.." && pwd)
	cd "$ROOT"
	export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
	mkdir -p "$TMPDIR" .tmp/release-dvui
	roc=${ROC:-$ROOT/tools/roc/roc}
	case $roc in /*) ;; *) roc=$ROOT/$roc ;; esac
	# shellcheck source=scripts/release-lib.sh
	. scripts/release-lib.sh
	die() { echo "release-dvui: $*" >&2; exit 1; }
	cmd=${1:-}
	case $cmd in
	steps) dvui_steps ;;
	prefetch) dvui_prefetch || die "prefetch: the dependencies were not fetched" ;;
	build)
		while IFS= read -r line; do
			echo "[release-dvui] build: $line" >&2
			case $line in *" prefetch") dvui_prefetch || die "prefetch failed"; continue ;; esac
			# shellcheck disable=SC2086
			scripts/job.sh heavy --peak -- $line || die "$line failed"
		done < <(dvui_steps)
		;;
	check)
		[ $# -eq 2 ] && [ -f "$2/urls.txt" ] || die "check RELEASE_DIR (a directory with urls.txt)"
		serve_pid=
		trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true' EXIT
		dvui_check "$2"
		;;
	[0-9]*.[0-9]*.[0-9]*)
		[[ $cmd =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $cmd is not MAJOR.MINOR.PATCH"
		rel=${2:-dist/$cmd}
		[ -f "$rel/manifest.json" ] || die "no release in $rel (scripts/release.sh $cmd)"
		rel=$(cd "$rel" && pwd)
		stage=$(mktemp -d "$ROOT/.tmp/release-dvui/stage.XXXXXX")
		home=$stage/home
		serve_pid=
		trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true; rm -rf "$stage"' EXIT
		trap 'exit 143' TERM
		new_home "$home"
		serve_dir "$rel" "$stage"
		release_dvui "$cmd" "$rel"
		echo "The DVUI bundles of $cmd in $rel:" >&2
		grep '^roc-boink-dvui' "$rel/urls.txt"
		;;
	*)
		sed -n '2,/^# defines starts with/p' "$0" | sed 's/^# \{0,1\}//'
		exit 2
		;;
	esac
fi
