#!/usr/bin/env bash
# The desktop platforms of a release as Roc URL platform bundles (REL3). An app names one by its
# release URL, as it names roc-boink-web:
#
#   pf: platform "https://github.com/Karakatiza666/roc-boink/releases/download/VERSION/roc-boink-blitz-HASH.tar.zst",
#
#   roc-boink-blitz   the Blitz platform (platforms/blitz, one main.roc for every app) with the
#                     dist host of three targets: x64glibc (x86_64 Linux, glibc 2.31 or newer),
#                     arm64glibc (AArch64 Linux) and x64mingw (x86_64 Windows, MinGW/UCRT).
#                     The one host links dev mode only into an app whose `main` has `dev`.
#
# The same run adds the plugin platform and its API package (scripts/release-plugin.sh:
# roc-boink-plugin, roc-boink-plugin-api) and the boink archives (scripts/release-tools.sh:
# boink-VERSION-TARGET.tar.gz for x86_64-linux, aarch64-linux, x86_64-windows and
# aarch64-macos, kind "tool" in manifest.json, not in urls.txt), and the DVUI platform with its
# package (scripts/release-dvui.sh: roc-boink-dvui-platform, the window platform at the root and
# the headless one in headless/, and roc-boink-dvui; header-dvui.roc), and the VS Code extension
# (scripts/release-vscode.sh: boink-vscode-VERSION.vsix, kind "editor", not in urls.txt), and
# boink as a Talon tool (scripts/release-boink-tool.sh: the platform roc-boink-tool with a host
# for each of its five targets, kind "platform", and the app bundle boink-HASH.tar.zst, kind
# "app", not in urls.txt, that `tln tool install Karakatiza666/roc-boink/boink@VERSION` builds), and
# the Android platform with its package (scripts/release-android.sh: roc-boink-android, the
# platform with the APK kit in android/, and roc-boink-mobile; header-android.roc).
#
#   scripts/release-platforms.sh steps [PLATFORM...]
#       the builds of the platforms' hosts, one command a line, in order (PLATFORM: blitz,
#       plugin, tools, dvui, vscode or boink-tool; the default is every one, in that order: the
#       Blitz hosts, the plugin host, boink for each tools target, the DVUI hosts, `npm ci` of the
#       extension, the hosts of the boink tool platform). Each is one capped
#       job (scripts/job.sh heavy: a cold cross build peaked at 6.5 GiB); run them one by one.
#   scripts/release-platforms.sh build [PLATFORM...]
#       run each line of `steps` as its own job: scripts/job.sh heavy --peak (not inside a job
#       of your own: each takes its own slot). Stops at the first failure.
#   DVUI_MAC_TARGETS=DIR scripts/release-platforms.sh VERSION [RELEASE_DIR]
#       after scripts/release.sh VERSION (RELEASE_DIR, default dist/VERSION: its manifest.json
#       gives the URL of roc-boink-core) and `build`: stage each platform, check the stage, bundle
#       it with `roc bundle --compression 19` as roc-boink-PLATFORM-HASH.tar.zst in RELEASE_DIR,
#       and add its row to manifest.json (kind "platform"), to urls.txt and its header
#       (header-PLATFORM.roc); SHA256SUMS is made again. A second run replaces the rows.
#       The stage (.tmp/release-platforms/stage/roc-boink-PLATFORM) has:
#         main.roc       the platform's main.roc with core by its release URL and only the
#                        shipped targets in `targets` (roc bundle refuses a listed target whose
#                        files are missing; the repository's main.roc keeps all five)
#         *.roc          the platform's other modules (git ls-files)
#         targets/T/     the host (libhost.a, its debug info stripped) and the C runtime files
#                        that main.roc's `inputs` of T name
#         LICENSE, THIRD_PARTY_NOTICES.md, THIRD_PARTY_LICENSES.md, licenses/
#                        scripts/blitz-licenses.py --bundle, checked with --verify
#       The checks of a stage before `roc bundle`: one core (no header names a package by a path,
#       main.roc names core by the release's URL) and the license files (--verify).
#   scripts/release-platforms.sh check [RELEASE_DIR]
#       the release as an x86_64 Linux user sees it: a fresh HOME and Roc cache, filled from a
#       local server of RELEASE_DIR (each bundle by its kind: a platform may expand to 512 MiB,
#       a package to 10 MiB), then per platform its check (Blitz: `roc build` of counter, todos
#       and its copy without `keep` on the URL, boink's build of todomvc; counter's M0
#       script, todos' harness script and todomvc's sets script headless; the
#       size-and-symbol test of scripts/package-blitz.sh dev-free; counter linked for arm64glibc
#       and x64mingw). Then check_platform of roc-boink-plugin: `roc build` of a plugin
#       copy's Build.roc on the plugin URLs (plugin_copy, release-lib.sh). Then the boink
#       archives (tools_check, scripts/release-tools.sh). Then the boink tool bundles
#       (boink_tool_check, scripts/release-boink-tool.sh: the bundles' contents, then `tln tool
#       install` through tests/release/talon_fake_api.py and `boink --version`). Then boink new
#       (new_check: the release's boink makes a web, blitz and dvui app from urls.txt on a local
#       server, and builds each). Then boink dev (tests/release/blitz_dev_url_test.sh: the
#       release's boink runs `boink dev` on a new Blitz app headless, and
#       tests/release/dvui_dev_url_test.sh on a new DVUI app). Then DVUI (dvui_check,
#       scripts/release-dvui.sh: window and headless builds on the URL, run headless; the
#       .boink app with the boink of `build`). Prints the sizes.
#   scripts/release-platforms.sh blitz-dev RELEASE_DIR
#       BD1: `boink dev` on a Blitz app with only roc and the release's boink. A copy of
#       RELEASE_DIR (scripts/release.sh's: core, html) gets roc-boink-blitz (staged as above,
#       the x64glibc host only) and the x86_64-linux boink archive; then
#       tests/release/blitz_dev_url_test.sh on it (boink new, then boink dev headless: build 1,
#       a markup swap with no build, a build that keeps the model). After the builds of
#       scripts/package-blitz.sh (host, crt) and `scripts/release-tools.sh build-one x86_64-linux`.
#   scripts/release-platforms.sh dvui-dev RELEASE_DIR
#       D3: `boink dev` on a DVUI app with only roc and the release's boink. A copy of RELEASE_DIR
#       gets the DVUI bundles (release_dvui) and the x86_64-linux boink archive; then
#       tests/release/dvui_dev_url_test.sh on it (boink new, then boink dev on a script: build 1,
#       a markup swap with no build, a build that keeps the model). After `scripts/release-dvui.sh
#       build` and `scripts/release-tools.sh build-one x86_64-linux`.
#   ROCCONSTEIN_URLS=FILE scripts/release-platforms.sh games RELEASE_DIR [PART...]
#       X4: a user who has no checkout makes a game. A copy of RELEASE_DIR gets roc-boink-blitz
#       and the DVUI bundles (x64glibc only), the plugin bundles, the headers of a game, the
#       x86_64-linux boink archive and boink-sound; then tests/release/games/run.sh on it. After
#       the builds of blitz-dev and dvui-dev, `zig build media-libs` and `zig build sound-tools`.
#   scripts/release-platforms.sh fetch RELEASE_DIR
#       into the Roc cache of the caller's HOME (XDG_CACHE_HOME): every bundle of RELEASE_DIR,
#       from a local server, by its kind. Then an app that names the release URLs builds with
#       no upload (Roc finds a bundle by its hash). For a machine of another OS (the runners).
#   scripts/release-platforms.sh serve RELEASE_DIR
#       serve RELEASE_DIR on 127.0.0.1 at a free port; print `NAME URL` of each bundle (the
#       local URL), then serve until stopped.
#
# A platform is a few functions named after it (PLATFORMS below): P_steps (the build
# commands), P_stage STAGE CORE_URL (fill the stage), P_verify STAGE (its license files),
# P_app (the app that check_platform builds under header-P.roc), P_check WORK HOME URL
# CORE_URL HTML_URL (the rest of the check, in the home that check_platform filled). Only blitz
# is such a platform (PLATFORMS below). The plugin host, boink and the DVUI hosts have build
# steps only (EXTRAS below), and their release and check functions are in release-plugin.sh,
# release-tools.sh, release-dvui.sh, release-vscode.sh and release-boink-tool.sh.
#
# Needs what the builds need (scripts/package-blitz.sh: cargo, the repo's tools/zig and
# tools/roc), python3, binutils (strip, ar) and rustup's llvm-tools (llvm-strip).
. "$(dirname "$0")/roc-env.sh"
set -euo pipefail
shopt -s inherit_errexit
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
mkdir -p "$TMPDIR"
roc=${ROC:-$ROOT/tools/roc/roc}
case $roc in /*) ;; *) roc=$ROOT/$roc ;; esac
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh
# shellcheck source=scripts/release-plugin.sh
. scripts/release-plugin.sh
# shellcheck source=scripts/release-tools.sh
. scripts/release-tools.sh
# shellcheck source=scripts/release-dvui.sh
. scripts/release-dvui.sh
# shellcheck source=scripts/release-vscode.sh
. scripts/release-vscode.sh
# shellcheck source=scripts/release-boink-tool.sh
. scripts/release-boink-tool.sh
# shellcheck source=scripts/release-android.sh
. scripts/release-android.sh
# shellcheck source=scripts/release-game.sh
. scripts/release-game.sh
WORK=$ROOT/.tmp/release-platforms
PLATFORMS="blitz"
# The parts with build steps but no platform function set: the plugin host, boink and the
# DVUI hosts (dvui_steps, release-dvui.sh).
EXTRAS="plugin tools dvui vscode boink-tool android"
plugin_steps() { echo "tools/zig/zig build plugin-host"; }
tools_steps() { local t; for t in $TOOLS_TARGETS; do echo "scripts/release-tools.sh build-one $t"; done; echo "tools/zig/zig build sound-tools"; }

die() { echo "release-platforms: $*" >&2; exit 1; }

# keep_targets MAIN TARGET...: the `targets` section of MAIN with only these targets (each
# `\t\tNAME: {` ... `\t\t},` block of another target goes, with the comment lines just above it).
keep_targets() {
	python3 -I - "$@" <<'PY'
import re, sys
path, keep = sys.argv[1], sys.argv[2:]
lines = open(path).read().split("\n")
out, i, section, seen = [], 0, False, []
while i < len(lines):
    l = lines[i]
    if l.startswith("\ttargets: {"):
        section = True
    elif section and l == "\t}":
        section = False
    m = re.match(r"^\t\t([a-z0-9]+): \{$", l) if section else None
    if m:
        if m.group(1) not in keep:
            while out and out[-1].startswith("\t\t#"):
                out.pop()
            while not lines[i].startswith("\t\t},"):
                i += 1
            i += 1
            continue
        seen.append(m.group(1))
    out.append(l)
    i += 1
if sorted(seen) != sorted(keep):
    sys.exit(f"{path}: the targets section has {seen}, not all of {keep}")
open(path, "w").write("\n".join(out))
PY
}

# target_inputs MAIN TARGET: the files of TARGET's `inputs` in MAIN, one a line (not `app`).
target_inputs() {
	python3 -I - "$1" "$2" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
m = re.search(r"^\t\t" + re.escape(sys.argv[2]) + r": \{\n\t\t\tinputs: \[([^\]]*)\]", s, re.M)
if not m:
    sys.exit(f"{sys.argv[1]}: no inputs of {sys.argv[2]}")
print("\n".join(re.findall(r'"([^"]+)"', m.group(1))))
PY
}

# one_core STAGE CORE_URL: no header of the stage names a package by a path (a second core, or a
# file outside the bundle), and main.roc names core by CORE_URL.
one_core() {
	local f bad=0
	while IFS= read -r f; do
		if grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$f" >&2; then
			echo "release-platforms: $f names a package by a path (a bundle has no path dependency; a second core)" >&2
			bad=1
		fi
	done < <(find "$1" -name '*.roc' | LC_ALL=C sort)
	grep -qF "core: \"$2\"," "$1/main.roc" || { echo "release-platforms: $1/main.roc does not name core by $2" >&2; bad=1; }
	[ $bad -eq 0 ]
}

# ---------------------------------------------------------------- Blitz
BLITZ_PF=platforms/blitz
BLITZ_REL=$ROOT/.tmp/blitz-release
# The shipped targets and the rust target of each cross-built host (x64glibc: the host step).
BLITZ_TARGETS="x64glibc arm64glibc x64mingw"
BLITZ_CROSS="aarch64-unknown-linux-gnu x86_64-pc-windows-gnullvm"

blitz_steps() {
	local t
	for s in sources host-deps host crt boink; do echo "scripts/package-blitz.sh build $s"; done
	for t in $BLITZ_CROSS; do
		echo "scripts/package-blitz.sh build cross-deps:$t"
		echo "scripts/package-blitz.sh build cross:$t"
	done
	for t in arm64glibc x64mingw; do echo "scripts/package-blitz.sh build crt:$t"; done
	echo "tools/zig/zig build media-libs"
}

blitz_host_of() { # roc target -> the built host
	case $1 in
	x64glibc) echo "$BLITZ_REL/host/libhost.a" ;;
	*) echo "$BLITZ_REL/host-$1/libhost.a" ;;
	esac
}

blitz_stage() { # STAGE CORE_URL
	local st=$1 core_url=$2 mods f t lib
	mods=$(git ls-files -- ":(glob)$BLITZ_PF/*.roc")
	[ -n "$mods" ] || die "no tracked $BLITZ_PF/*.roc (git ls-files)"
	for f in $mods; do cp "$f" "$st/"; done
	keep_targets "$st/main.roc" $BLITZ_TARGETS || die "the targets of $st/main.roc"
	replace "$st/main.roc" 'core: "../../packages/core/main.roc"' "core: \"$core_url\"" || die "no core path in $BLITZ_PF/main.roc"
	for t in $BLITZ_TARGETS; do
		lib=$(blitz_host_of "$t")
		[ -f "$lib" ] || die "no host for $t ($lib): run scripts/release-platforms.sh build"
		mkdir -p "$st/targets/$t"
		cp "$lib" "$st/targets/$t/libhost.a"
		for f in $(target_inputs "$st/main.roc" "$t"); do
			[ "$f" = libhost.a ] || cp "$BLITZ_PF/targets/$t/$f" "$st/targets/$t/" || die "no C runtime file $f of $t (scripts/package-blitz.sh build crt:$t)"
		done
		# The host and the C runtime files: no debug info, deterministic archives (RB1).
		chmod -R u+w "$st/targets/$t"
		scripts/package-blitz.sh strip-archive "$st/targets/$t" || die "the link inputs of $t were not normalized"
		echo "[release-platforms] blitz $t: libhost.a $(stat -c %s "$st/targets/$t/libhost.a") B (stripped, $(stat -c %s "$lib") B before), the C runtime files $(du -sb --exclude=libhost.a "$st/targets/$t" | cut -f1) B" >&2
	done
	media_libs "$st" $BLITZ_TARGETS
	python3 -I scripts/blitz-licenses.py --bundle "$st" || die "the license files of the Blitz bundle"
	python3 -I scripts/app-notices.py --stage blitz "$st" || die "the notices of the Blitz bundle"
	stage_template blitz "$st"
}
# The app that check_platform builds: its body under header-blitz.roc.
blitz_app() { echo examples/blitz/counter_l3/counter.roc; }
blitz_verify() { python3 -I scripts/blitz-licenses.py --bundle --verify "$1"; }

# The Blitz check: the apps of the release smoke on the URL, built with roc (and boink) alone.
blitz_check() { # WORK HOME URL CORE_URL HTML_URL
	local w=$1 home=$2 url=$3 core_url=$4 html_url=$5 fails=0 app exe src t
	local boink=$BLITZ_REL/boink/bin/boink
	[ -x "$boink" ] || die "no $boink (scripts/package-blitz.sh build boink)"
	bad() { echo "[release-platforms] FAIL: blitz: $*"; fails=$((fails + 1)); }
	mkdir -p "$w/bin" "$w/blitz/todomvc"
	ln -sf "$roc" "$w/bin/roc"
	cp examples/blitz/counter_l3/counter.roc examples/blitz/todos_l3/todos.roc examples/blitz/todos_l3/todos.css examples/blitz/todos_l3/tw.css "$w/blitz/"
	cp examples/blitz/todomvc/app.roc examples/blitz/todomvc/TodoMvc.boink "$w/blitz/todomvc/"
	sed 's/^main = App\.{ init!, view, keep }$/main = App.{ init!, view }/' "$w/blitz/todos.roc" > "$w/blitz/todos_nokeep.roc"
	grep -qx 'main = App.{ init!, view }' "$w/blitz/todos_nokeep.roc" || bad "no copy of todos without keep (its main changed)"
	# The headers name the URLs: the platform, core and html of the release.
	for src in "$w"/blitz/*.roc "$w/blitz/todomvc/app.roc"; do
		python3 -I - "$src" "$url" "$core_url" "$html_url" <<'PY' || die "the header of $src"
import re, sys
path, pf, core, html = sys.argv[1:]
s = open(path).read()
t = re.sub(r'^(\s*)pf: platform "[^"]*",$', lambda m: f'{m.group(1)}pf: platform "{pf}",', s, count=1, flags=re.M)
t = re.sub(r'^(\s*)core: "[^"]*",$', lambda m: f'{m.group(1)}core: "{core}",', t, count=1, flags=re.M)
t = re.sub(r'^(\s*)html: "[^"]*",$', lambda m: f'{m.group(1)}html: "{html}",', t, count=1, flags=re.M)
if t.count(pf) != 1 or t.count(core) != 1 or re.search(r'^[^#]*: (platform )?"\.', t, re.M):
    sys.exit(f"{path}: the header does not name the URLs")
open(path, "w").write(t)
PY
	done
	local -a renv=(env -i PATH="$w/bin" HOME="$home" XDG_CACHE_HOME="$home/.cache" TMPDIR="$TMPDIR")
	for app in counter todos todos_nokeep; do
		if (cd "$w/blitz" && "${renv[@]}" roc build $ROC_LOWER --opt=speed "$app.roc" > "$w/$app.build" 2>&1) && [ -x "$w/blitz/$app" ]; then
			echo "[release-platforms] blitz: roc build $app.roc on the URL: $(stat -c %s "$w/blitz/$app") B ($(strip -o "$w/blitz/$app.stripped" "$w/blitz/$app" && stat -c %s "$w/blitz/$app.stripped") B stripped)"
		else
			bad "roc build $app.roc"
			tail -15 "$w/$app.build"
		fi
	done
	# boink's build of the template app (its `ops`), as bin/boink-build of the SDK runs it.
	exe=$w/blitz/todomvc/app-ops
	if (cd "$w/blitz/todomvc" && "${renv[@]}" "$boink" build --roc=roc --output="$exe" app.roc > "$w/todomvc.build" 2>&1) && [ -x "$exe" ]; then
		echo "[release-platforms] blitz: boink build todomvc/app.roc on the URL: $(stat -c %s "$exe") B"
	else
		bad "boink build todomvc/app.roc"
		tail -15 "$w/todomvc.build"
	fi
	# Headless: the harness, no window (and no display, no D-Bus session).
	local -a hl=(env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS)
	exe=$w/blitz/counter
	if [ -x "$exe" ]; then
		if (cd / && "${hl[@]}" timeout 60 "$exe" --boink-check --boink-script "$ROOT/tests/blitz/m0/counter.txt" > "$w/counter.out" 2> "$w/counter.err") && diff -u tests/blitz/m0/counter.expected "$w/counter.out" > /dev/null; then
			echo "[release-platforms] blitz: counter: the M0 script's output equals tests/blitz/m0/counter.expected"
		else
			bad "counter: the M0 script"
			diff -u tests/blitz/m0/counter.expected "$w/counter.out" | head -20
			tail -5 "$w/counter.err"
		fi
	fi
	exe=$w/blitz/todos
	if [ -x "$exe" ]; then
		if (cd "$ROOT" && "${hl[@]}" timeout 120 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/m2/todos.txt" > "$w/todos.out" 2> "$w/todos.err") && diff -u tests/blitz/m2/todos.expected "$w/todos.out" > /dev/null; then
			echo "[release-platforms] blitz: todos: the harness script tests/blitz/m2/todos.txt passes"
		else
			bad "todos: tests/blitz/m2/todos.txt"
			diff -u tests/blitz/m2/todos.expected "$w/todos.out" | head -20
			tail -5 "$w/todos.err"
		fi
	fi
	exe=$w/blitz/todomvc/app-ops
	if [ -x "$exe" ]; then
		if (cd "$ROOT" && "${hl[@]}" BOINK_ALLOC_TAG=ops timeout 120 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/sets/todomvc.txt" > "$w/todomvc.out" 2> "$w/todomvc.err"); then
			echo "[release-platforms] blitz: todomvc: the sets script tests/blitz/sets/todomvc.txt passes"
		else
			bad "todomvc: tests/blitz/sets/todomvc.txt"
			grep -A3 FAIL "$w/todomvc.out" | head -12
			tail -5 "$w/todomvc.err"
		fi
	fi
	# The size-and-symbol test (FL1b F3) on the executables built from the URL.
	if ! scripts/package-blitz.sh dev-free "$w/blitz/counter" "$w/blitz/todos" "$w/blitz/todomvc/app-ops" "$w/blitz/todos_nokeep"; then
		fails=$((fails + 1))
	fi
	# The other two targets link from the URL (they run on their own OS: the runners).
	for t in arm64glibc x64mingw; do
		exe=$w/blitz/counter-$t
		[ $t = x64mingw ] && exe=$exe.exe
		if (cd "$w/blitz" && "${renv[@]}" roc build $ROC_LOWER --opt=speed --target=$t --output="$exe" counter.roc > "$w/counter-$t.build" 2>&1) && python3 -I - "$exe" "$t" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read(4096)
if sys.argv[2] == "x64mingw":
    ok = d[:2] == b"MZ" and d[struct.unpack_from("<I", d, 0x3c)[0]:][:6] == b"PE\0\0\x64\x86"
else:
    ok = d[:4] == b"\x7fELF" and struct.unpack_from("<H", d, 18)[0] == 183
sys.exit(0 if ok else 1)
PY
		then
			echo "[release-platforms] blitz: counter linked for $t on the URL: $(stat -c %s "$exe") B"
		else
			bad "roc build --target=$t counter.roc"
			tail -15 "$w/counter-$t.build"
		fi
	done
	[ $fails -eq 0 ]
}

# ---------------------------------------------------------------- the release directory
# manifest_core RELEASE_DIR VERSION: the base URL and the URLs of core and html, from the
# manifest of scripts/release.sh; fails unless the manifest is that version's and the bundles'
# bytes are the manifest's.
manifest_urls() {
	python3 -I - "$1" "$2" <<'PY'
import hashlib, json, os, sys
rel, version = sys.argv[1:]
path = os.path.join(rel, "manifest.json")
try:
    m = json.load(open(path))
except (OSError, ValueError) as e:
    sys.exit(f"release-platforms: no manifest {path} of scripts/release.sh {version} ({e})")
if m.get("version") != version:
    sys.exit(f"release-platforms: {path} is the release {m.get('version')!r}, not {version!r}")
files = {f["name"]: f for f in m["files"]}
print(m["base_url"].rstrip("/"))
for name in ("roc-boink-core", "roc-boink-html"):
    f = files.get(name) or sys.exit(f"release-platforms: {path} names no {name}")
    data = open(os.path.join(rel, f["file"]), "rb").read()
    if hashlib.sha256(data).hexdigest() != f["sha256"]:
        sys.exit(f"release-platforms: {f['file']} is not the manifest's")
    print(f["url"])
PY
}

# add_row RELEASE_DIR NAME FILE URL STAGE: the bundle's row in manifest.json (a row of that name
# is replaced, its old file removed) and urls.txt. Its kind is the first word of the staged
# main.roc's header, as release.sh writes it: a platform, which Roc lets expand to 512 MiB (a
# package: 10 MiB). fetch_all reads it.
add_row() {
	python3 -I - "$@" <<'PY'
import hashlib, json, os, re, sys
rel, name, file, url, stage = sys.argv[1:]
path = os.path.join(rel, "manifest.json")
m = json.load(open(path))
data = open(os.path.join(rel, file), "rb").read()
kind = re.sub(r"(?m)^\s*#.*\n", "", open(os.path.join(stage, name, "main.roc")).read()).split(None, 1)[0]
if kind not in ("platform", "package"):
    sys.exit(f"{name}: main.roc starts with {kind!r}, not platform or package")
row = {"name": name, "kind": kind, "hash": file[len(name) + 1:-len(".tar.zst")], "file": file, "url": url,
       "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}
for old in [f for f in m["files"] if f["name"] == name and f["file"] != file]:
    if os.path.exists(os.path.join(rel, old["file"])):
        os.remove(os.path.join(rel, old["file"]))
m["files"] = [f for f in m["files"] if f["name"] != name] + [row]
with open(path, "w") as f:
    json.dump(m, f, indent=2)
    f.write("\n")
urls = [l for l in open(os.path.join(rel, "urls.txt")).read().splitlines() if l.split()[0] != name] + [f"{name} {url}"]
open(os.path.join(rel, "urls.txt"), "w").write("\n".join(urls) + "\n")
PY
}

# engine_urls RELEASE_DIR: the urls.txt of the rocconstein release that the bundle rocco of
# RELEASE_DIR names, from ROCCONSTEIN_URLS as for scripts/release.sh. Empty when it has no rocco.
engine_urls() {
	grep -q '^rocco ' "$1/urls.txt" || return 0
	[ -f "${ROCCONSTEIN_URLS:-}" ] || die "ROCCONSTEIN_URLS is not set to a file: $1 has the bundle rocco, so give the urls.txt that scripts/release.sh got, with its manifest.json beside it"
	echo "$ROCCONSTEIN_URLS"
}

sums() { (cd "$1" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum > SHA256SUMS); }

release() { # VERSION [RELEASE_DIR]
	local version=$1 rel=${2:-dist/$1} urls base core_url p st file
	[ -d "$rel" ] || die "no release directory $rel (scripts/release.sh $version)"
	rel=$(cd "$rel" && pwd)
	# The DVUI bundle has arm64mac from the Mac job (release-dvui.sh): check now, before the long steps.
	if [ "${DVUI_NO_MAC:-}" != 1 ]; then
		[ -n "${DVUI_MAC_TARGETS:-}" ] && DVUI_MAC_TARGETS=$(cd "$DVUI_MAC_TARGETS" 2> /dev/null && pwd) || die "set DVUI_MAC_TARGETS to the dvui-arm64mac/ of the Mac job (docs/RELEASING.md section 3), or DVUI_NO_MAC=1 for a test run"
		export DVUI_MAC_TARGETS
		dvui_mac_given "$rel/manifest.json"
	fi
	urls=$(manifest_urls "$rel" "$version") || exit 1
	base=$(sed -n 1p <<< "$urls")
	core_url=$(sed -n 2p <<< "$urls")
	# release-lib.sh's bundle: the stage of NAME is $stage/NAME, the bundle goes into $new, and
	# roc runs with $home.
	stage=$WORK/stage new=$rel home=$WORK/home
	rm -rf "$stage" "$home"
	mkdir -p "$stage"
	new_home "$home"
	# roc bundle resolves the platform's packages: core from a local server of the release, into
	# the Roc cache of $home (by its hash, so the release URL need not be live).
	serve_pid=
	trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true' EXIT
	serve_dir "$rel" "$stage"
	fetch "$home" "$stage" "${core_url##*/}" package || die "cannot fetch ${core_url##*/} from the local server"
	for p in $PLATFORMS; do
		st=$stage/roc-boink-$p
		mkdir -p "$st"
		"${p}_stage" "$st" "$core_url"
		one_core "$st" "$core_url" || die "the stage of $p has a second core"
		"${p}_verify" "$st" || die "the license files of the stage of $p"
		file=$(bundle "roc-boink-$p")
		add_row "$rel" "roc-boink-$p" "$file" "$base/$file" "$stage"
		cat > "$rel/header-$p.roc" <<-ROC
			# An app on the $p platform of Boink $version: \`main = App.{ init!, view }\`.
			# msgpack: "$(msgpack_url)"
			app [Model, main] {
			${TAB}pf: platform "$base/$file",
			${TAB}core: "$core_url",
			${TAB}html: "$(sed -n 3p <<< "$urls")",
			${TAB}roc: "$(tr -d ' \n' < .roc-version)",
			}
		ROC
		one_core_header "$rel/header-$p.roc" "$core_url"
		header_msgpack "$rel/header-$p.roc" || die "header-$p.roc"
		echo "[release-platforms] $file: $(stat -c %s "$rel/$file") B, $(du -sb --apparent-size "$st" | cut -f1) B expanded" >&2
	done
	# The plugin platform and its API package (release-plugin.sh), then the boink archives
	# (release-tools.sh: manifest.json rows only).
	release_plugin "$version" "$base"
	local engine
	engine=$(engine_urls "$rel")
	release_plugins "$version" "$base" "$engine"
	release_tools "$version" "$rel" "$base"
	release_vscode "$version" "$rel" "$base"
	# The boink tool platform and the app that Talon builds (release-boink-tool.sh).
	release_boink_tool "$version" "$base" > /dev/null
	# The DVUI platform (both hosts) and its package (release-dvui.sh; DVUI_MAC_TARGETS).
	release_dvui "$version" "$rel"
	# The Android platform and its package (release-android.sh, PLAN.md A8).
	release_android "$version" "$rel"
	[ -z "$engine" ] || game_headers "$rel" "$engine"
	sums "$rel"
	echo "[release-platforms] $rel: $(echo $PLATFORMS | sed 's/[^ ]*/roc-boink-&/g') roc-boink-plugin roc-boink-plugin-api plugin-markdown plugin-rocl ${engine:+plugin-assets plugin-lint plugin-scenery }roc-boink-dvui-platform roc-boink-dvui roc-boink-tool roc-boink-android roc-boink-mobile in manifest.json, urls.txt and SHA256SUMS; the boink archives and the boink app bundle in manifest.json and SHA256SUMS" >&2
}
TAB=$'\t'
one_core_header() { # HEADER CORE_URL
	! grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$1" >&2 || die "$1 has a path dependency"
	grep -qF "core: \"$2\"," "$1" || die "$1 does not name core by $2"
}

check() { # [RELEASE_DIR]
	local rel=${1:-} w home p url urls core_url html_url fails=0 f
	[ -n "$rel" ] || die "check RELEASE_DIR"
	rel=$(cd "$rel" && pwd)
	w=$WORK/check
	rm -rf "$w"
	mkdir -p "$w"
	home=$w/home
	serve_pid=
	trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true' EXIT
	core_url=$(url_of roc-boink-core "$rel")
	html_url=$(url_of roc-boink-html "$rel")
	for p in $PLATFORMS; do
		url=$(url_of "roc-boink-$p" "$rel") || die "$rel/urls.txt has no roc-boink-$p"
		# check_platform (release-lib.sh): a local server of the release, an empty home, every
		# bundle fetched by its kind, then `roc build` of the platform's first app (header-P.roc
		# and its body), which names the release URLs. The platform's check goes on in that home.
		mkdir -p "$w/$p"
		app=$("${p}_app")
		{ cat "$rel/header-$p.roc"; sed '1,/^}$/d' "$app"; } > "$w/$p/main.roc"
		check_platform "$home" "$w/serve" "$rel" "roc-boink-$p" "$w/$p/main.roc" || die "check_platform of roc-boink-$p"
		f=${url##*/}
		h=${f##*-}
		h=${h%.tar.zst}
		echo "[release-platforms] $p: check_platform built $app (header-$p.roc) on the URL from a fresh Roc cache; $f, $(stat -c %s "$rel/$f") B download, $(du -sb --apparent-size "$home/.cache/roc/packages/$h" | cut -f1) B expanded in the Roc cache"
		"${p}_check" "$w/$p" "$home" "$url" "$core_url" "$html_url" || fails=$((fails + 1))
	done
	# The plugin platform: a plugin copy whose Build.roc names the plugin URLs.
	local web_url pf_url api_url
	web_url=$(url_of roc-boink-web "$rel") || die "$rel/urls.txt has no roc-boink-web"
	if export_bundle_check "$rel/${web_url##*/}"; then
		echo "[release-platforms] web: the bundle holds the export host of each target"
	else
		echo "[release-platforms] FAIL: web: an export host of roc-boink-web"
		fails=$((fails + 1))
	fi
	pf_url=$(url_of roc-boink-plugin "$rel") || die "$rel/urls.txt has no roc-boink-plugin"
	api_url=$(url_of roc-boink-plugin-api "$rel") || die "$rel/urls.txt has no roc-boink-plugin-api"
	mkdir -p "$w/plugin"
	plugin_copy "$w/plugin/app" "$pf_url" "$api_url" || die "plugin_copy"
	if check_platform "$w/plugin-home" "$w/serve" "$rel" roc-boink-plugin "$w/plugin/app/Build.roc" && [ -x "$w/plugin/app/Build" ]; then
		echo "[release-platforms] plugin: check_platform built the plugin runner of a plugin copy on the URLs from a fresh Roc cache"
	else
		echo "[release-platforms] FAIL: plugin: check_platform of roc-boink-plugin"
		fails=$((fails + 1))
	fi
	# The other targets: the bundle holds their hosts, and roc links each runner from it.
	if plugin_bundle_check "$rel/${pf_url##*/}" && plugin_cross_check "$w/plugin-home" "$w/plugin/app"; then
		echo "[release-platforms] plugin: the bundle holds the host of each target, and roc links each runner from it"
	else
		echo "[release-platforms] FAIL: plugin: a target of roc-boink-plugin"
		fails=$((fails + 1))
	fi
	tools_check "$rel" || fails=$((fails + 1))
	# No build-machine path (the build root, $HOME, a runner or a Zig cache) in any asset.
	if python3 -I "$ROOT/scripts/release-path-scan.py" "$rel" "$ROOT"; then
		echo "[release-platforms] path-scan: no build-machine path in the assets"
	else
		echo "[release-platforms] FAIL: path-scan: build-machine paths in the assets (scripts/release-path-scan.py)"
		fails=$((fails + 1))
	fi
	vscode_check "$rel" || fails=$((fails + 1))
	# The boink tool bundles: installed with Talon through the fake GitHub API (a subshell: its
	# `die` stops only this check).
	if (boink_tool_check "$rel" "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$rel/manifest.json")" "$w/boink-tool"); then
		echo "[release-platforms] boink-tool: the bundles install with tln tool install, and boink --version prints the version"
	else
		echo "[release-platforms] FAIL: boink-tool: boink_tool_check"
		fails=$((fails + 1))
	fi
	# boink new (BN1): the release's boink downloads urls.txt from a local server.
	if new_check "$rel" "$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$rel/manifest.json")" "$w/new"; then
		echo "[release-platforms] new: boink new of web, blitz and dvui from the release's urls.txt, each built from a fresh Roc cache"
	else
		echo "[release-platforms] FAIL: new: new_check"
		fails=$((fails + 1))
	fi
	# boink dev (BD1): the release's boink runs dev mode on a new Blitz app from the URL bundle.
	if BOINK= bash tests/release/blitz_dev_url_test.sh "$rel" "$w/blitz-dev"; then
		echo "[release-platforms] blitz-dev: boink dev on a new Blitz app from the release (build, markup swap, build with the model kept)"
	else
		echo "[release-platforms] FAIL: blitz-dev: tests/release/blitz_dev_url_test.sh"
		fails=$((fails + 1))
	fi
	# boink dev (D3): the release's boink runs dev mode on a new DVUI app from the URL bundle.
	if BOINK= bash tests/release/dvui_dev_url_test.sh "$rel" "$w/dvui-dev"; then
		echo "[release-platforms] dvui-dev: boink dev on a new DVUI app from the release (build, markup swap, build with the model kept)"
	else
		echo "[release-platforms] FAIL: dvui-dev: tests/release/dvui_dev_url_test.sh"
		fails=$((fails + 1))
	fi
	# DVUI: its .boink app is built with the boink of `build` (unless BOINK names another).
	BOINK=${BOINK:-$BLITZ_REL/boink/bin/boink} dvui_check "$rel" || fails=$((fails + 1))
	[ $fails -eq 0 ] || die "$fails platform check(s) failed"
	echo "[release-platforms] check: all passed ($PLATFORMS $EXTRAS)"
}

# all_steps [PLATFORM...]: the prefetch of the dependencies (once, first: a fresh tree needs
# them for every build), then the steps of each platform, a line once.
all_steps() {
	echo "scripts/release-dvui.sh prefetch"
	local p
	for p in ${@:-$PLATFORMS $EXTRAS}; do "${p}_steps"; done | awk '!seen[$0]++'
}

# new_check RELEASE_DIR VERSION WORK: `boink new` as a user runs it (BN1). The x86_64-linux boink
# of the release downloads urls.txt from tests/release/talon_fake_api.py (the GitHub download
# route on 127.0.0.1, through BOINK_RELEASE_BASE); for web, blitz and dvui the app must be its
# template with only the placeholders replaced (scripts/boink-new-check.py compare), and
# `boink check` and `boink build` of it pass on the URLs from a fresh Roc cache, which fetch_all
# fills from a local server. Each platform bundle has template/, equal to templates/new/P/.
# The placeholders of templates/new/ resolve against urls.txt (with manifest-macos.json and
# manifest-ios.json when the release directory has them; else that template is not resolved here), and the templates
# keep the template rules (boink-new-check.py rules: the keys against this release's assets).
new_check() {
	local rel=$1 version=$2 w=$3 api port boink p rc=0 url h tdir log known=0
	local -a lists=("$rel/urls.txt")
	rm -rf "$w"
	mkdir -p "$w/x" "$w/serve" "$w/rocbin" "$w/tpl"
	tar -xzf "$rel/boink-$version-x86_64-linux.tar.gz" -C "$w/x" || { echo "new_check: no x86_64-linux archive" >&2; return 1; }
	boink=$w/x/bin/boink
	ln -s "$roc" "$w/rocbin/roc"
	cp -r templates/new/. "$w/tpl/"
	if [ -f "$rel/manifest-macos.json" ]; then lists+=("$rel/manifest-macos.json"); else rm -r "$w/tpl/macos"; fi
	if [ -f "$rel/manifest-ios.json" ]; then lists+=("$rel/manifest-ios.json"); else rm -r "$w/tpl/ios"; fi
	# A8 (experiments/skip-cross-compile PLAN.md): with no android bundle in urls.txt, android is a known failure (counted, not blocking).
	if ! grep -q '^roc-boink-android ' "$rel/urls.txt"; then
		rm -r "$w/tpl/android"
		echo "KNOWN FAIL android: no roc-boink-android bundle in urls.txt (PLAN.md A8)"
		known=1
	fi
	python3 -I scripts/boink-new-check.py resolve "$w/tpl" "${lists[@]}" || return 1
	python3 -I scripts/boink-new-check.py rules "$w/tpl" "${lists[@]}" || return 1
	serve_dir "$rel" "$w/serve" || return 1
	RELEASE_NO_SEED=1 new_home "$w/home"
	fetch_all "$w/home" "$w/serve" "$rel" || rc=1
	kill "$serve_pid" 2> /dev/null || true
	wait "$serve_pid" 2> /dev/null || true
	serve_pid=
	[ $rc = 0 ] || { echo "new_check: cannot fetch the bundles of $rel" >&2; return 1; }
	python3 -I tests/release/talon_fake_api.py "$rel" "$version" --port-file "$w/port" --deadline 590 2> "$w/api.log" &
	api=$!
	timeout 20 bash -c 'until [ -f "$1" ]; do sleep 0.1; done' _ "$w/port" || { kill "$api"; echo "new_check: the fake API did not start" >&2; return 1; }
	port=$(cat "$w/port")
	local -a renv=(env -i PATH="$w/rocbin:/usr/bin:/bin" HOME="$w/home" XDG_CACHE_HOME="$w/home/.cache" TMPDIR="$TMPDIR")
	for p in web blitz dvui $([ $known = 0 ] && echo android); do
		case $p in dvui) url=$(url_of roc-boink-dvui-platform "$rel") ;; *) url=$(url_of "roc-boink-$p" "$rel") ;; esac
		h=${url##*/}
		h=${h##*-}
		tdir=$w/home/.cache/roc/packages/${h%.tar.zst}/template
		if ! diff -r "templates/new/$p" "$tdir" > /dev/null; then echo "new_check: the $p bundle's template/ is not templates/new/$p" >&2; rc=1; continue; fi
		if ! log=$("${renv[@]}" BOINK_RELEASE_BASE="http://127.0.0.1:$port/Karakatiza666/roc-boink/releases/download/" timeout 120 "$boink" new "$w/$p" --platform=$p 2>&1); then
			printf '%s\n' "$log" >&2; echo "new_check: boink new --platform=$p" >&2; rc=1; continue
		fi
		python3 -I scripts/boink-new-check.py compare "templates/new/$p" "$w/$p" "$rel/urls.txt" || { rc=1; continue; }
		for c in check build; do
			if log=$(cd "$w/$p" && "${renv[@]}" timeout 500 "$boink" $c --roc=roc app.roc 2>&1); then
				echo "[release-platforms] new: $p: boink $c of the new app on the URLs passed"
			else
				printf '%s\n' "$log" | tail -20 >&2; echo "new_check: boink $c of the new $p app" >&2; rc=1
			fi
		done
	done
	kill "$api" 2> /dev/null || true
	wait "$api" 2> /dev/null || true
	echo "[release-platforms] new: summary: known failures: $known (grep KNOWN FAIL), real failures: $rc"
	return $rc
}

# test_release NAME RELEASE_DIR: a copy of RELEASE_DIR (a release of scripts/release.sh) to add
# bundles for x86_64 Linux to: $rel in $w, with its $version and $base, the $stage and $home of
# release-lib.sh, and a local server.
test_release() {
	local src urls core_url
	src=$(cd "$2" && pwd)
	w=$WORK/$1
	rel=$w/rel
	rm -rf "$w"
	mkdir -p "$w/stage"
	cp -r "$src" "$rel"
	version=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$rel/manifest.json") || die "no version in $rel/manifest.json"
	urls=$(manifest_urls "$rel" "$version") || exit 1
	base=$(sed -n 1p <<< "$urls")
	stage=$w/stage new=$rel home=$w/home
	new_home "$home"
	serve_pid=
	trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true' EXIT
	serve_dir "$rel" "$stage"
	core_url=$(sed -n 2p <<< "$urls")
	fetch "$home" "$stage" "${core_url##*/}" package || die "cannot fetch ${core_url##*/} from the local server"
}

# add_test_blitz: roc-boink-blitz, staged as `VERSION` stages it, with the x64glibc host only.
add_test_blitz() {
	local core_url st=$stage/roc-boink-blitz file
	core_url=$(url_of roc-boink-core "$rel")
	mkdir -p "$st"
	BLITZ_TARGETS=x64glibc blitz_stage "$st" "$core_url"
	one_core "$st" "$core_url" || die "the stage of blitz has a second core"
	blitz_verify "$st" || die "the license files of the stage of blitz"
	file=$(bundle roc-boink-blitz)
	add_row "$rel" roc-boink-blitz "$file" "$base/$file" "$stage"
}

# add_test_dvui: the DVUI bundles. arm64mac only when the Mac job's directory is given.
add_test_dvui() {
	[ -n "${DVUI_MAC_TARGETS:-}" ] || export DVUI_NO_MAC=1
	release_dvui "$version" "$rel"
}

# test_release_ready: the boink archive of x86_64-linux, then the server stops.
test_release_ready() {
	tools_stage x86_64-linux "$w/tools"
	tools_tar "$w/tools" "$rel/boink-$version-x86_64-linux.tar.gz"
	kill "$serve_pid" 2> /dev/null || true
	wait "$serve_pid" 2> /dev/null || true
	serve_pid=
}

# blitz_dev RELEASE_DIR: `boink dev` on a Blitz app from a release-shaped bundle (BD1), with no
# checkout reachable.
blitz_dev() {
	local w rel version base
	test_release blitz-dev "$1"
	add_test_blitz
	test_release_ready
	bash tests/release/blitz_dev_url_test.sh "$rel" "$w/test"
}

# dvui_dev RELEASE_DIR: the same for a DVUI app (D3).
dvui_dev() {
	local w rel version base
	test_release dvui-dev "$1"
	add_test_dvui
	test_release_ready
	bash tests/release/dvui_dev_url_test.sh "$rel" "$w/test"
}

# games RELEASE_DIR [GAME...]: what a user does who has no checkout, for games, on the web, Blitz and
# DVUI (tests/release/games/run.sh).
games() {
	local w rel version base engine
	engine=$(engine_urls "$1")
	[ -n "$engine" ] || die "games: $1 has no rocco (ROCCONSTEIN_URLS=none)"
	test_release games "$1"
	add_test_blitz
	dvui_test_targets=x64glibc add_test_dvui
	release_plugin "$version" "$base"
	release_plugins "$version" "$base" "$engine"
	game_headers "$rel" "$engine"
	sound_pinned zig-out/sound/x86_64-linux/boink-sound x86_64-linux || die "no boink-sound of the pins (tools/zig/zig build sound-tools)"
	install -m 0755 zig-out/sound/x86_64-linux/boink-sound "$rel/boink-sound-$version-x86_64-linux"
	test_release_ready
	sums "$rel"
	shift
	bash tests/release/games/run.sh "$rel" "$(dirname "$engine")" "$w/test" "$@"
}

cmd=${1:-}
case $cmd in
steps)
	shift
	all_steps "$@"
	;;
build)
	shift
	while IFS= read -r line; do
		echo "[release-platforms] build: $line" >&2
		# The prefetch retries in capped jobs of its own (zig_prefetch), not inside a job.
		case $line in *" prefetch") dvui_prefetch || die "prefetch failed"; continue ;; esac
		# shellcheck disable=SC2086
		scripts/job.sh heavy --peak -- env ROC="$roc" $line || die "$line failed"
	done < <(all_steps "$@")
	;;
check) shift; check "$@" ;;
blitz-dev) [ $# -eq 2 ] && [ -f "$2/manifest.json" ] || die "blitz-dev RELEASE_DIR (a release of scripts/release.sh)"; blitz_dev "$2" ;;
dvui-dev) [ $# -eq 2 ] && [ -f "$2/manifest.json" ] || die "dvui-dev RELEASE_DIR (a release of scripts/release.sh)"; dvui_dev "$2" ;;
games) [ $# -ge 2 ] && [ -f "$2/manifest.json" ] || die "games RELEASE_DIR [PART...] (a release of scripts/release.sh)"; shift; games "$@" ;;
fetch)
	[ $# -eq 2 ] && [ -f "$2/urls.txt" ] || die "fetch RELEASE_DIR (a directory with urls.txt)"
	rel=$(cd "$2" && pwd)
	w=$(mktemp -d "$TMPDIR/release-platforms.XXXXXX")
	serve_pid=
	trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true; rm -rf "$w"' EXIT
	serve_dir "$rel" "$w"
	h=$HOME
	[ -z "${XDG_CACHE_HOME:-}" ] || [ "$XDG_CACHE_HOME" = "$HOME/.cache" ] || die "fetch writes \$HOME/.cache/roc: set XDG_CACHE_HOME to \$HOME/.cache or unset it"
	fetch_all "$h" "$w" "$rel"
	echo "[release-platforms] fetched every bundle of $rel/urls.txt into $h/.cache/roc/packages"
	;;
serve)
	[ $# -eq 2 ] && [ -f "$2/urls.txt" ] || die "serve RELEASE_DIR (a directory with urls.txt)"
	rel=$(cd "$2" && pwd)
	w=$(mktemp -d "$TMPDIR/release-platforms.XXXXXX")
	serve_pid=
	trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true; rm -rf "$w"' EXIT
	serve_dir "$rel" "$w"
	while read -r name url; do echo "$name http://127.0.0.1:$serve_port/${url##*/}"; done < "$rel/urls.txt"
	wait "$serve_pid"
	;;
[0-9]*.[0-9]*.[0-9]*)
	[[ $cmd =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $cmd is not MAJOR.MINOR.PATCH"
	shift
	release "$cmd" "$@"
	;;
*)
	sed -n '2,/^\. "\$(dirname/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
	exit 2
	;;
esac
