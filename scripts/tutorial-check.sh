#!/usr/bin/env bash
# Check and build every lesson app of the tutorial (tutorial/README.md).
#
#   scripts/tutorial-check.sh [web|blitz|dvui|macos|phone|DIR...]
#
# No argument or `web`: each lesson folder NN-*/ of tutorial/basics, web, routes, assets, data,
# templates and motion with an app.roc gets `boink check`, `boink test` when a .boink or .roc file
# of it has an `expect`, then `boink build` into .tmp/tutorial/ (a web lesson ends as a wasm file).
# `blitz`: tutorial/blitz the same, as a native executable. Its script tests/tutorial/blitz/NAME.txt
# runs headless (`--boink-ui`), when there is one.
# `dvui`: tutorial/dvui with the headless host. tests/tutorial/dvui/NAME.txt runs (`--boink-test`).
# `macos`: tutorial/macos with the Linux test host, which has no AppKit: the steps of
# tests/tutorial/macos/NAME.steps run, or `start` alone. Nothing of it shows how an app looks.
# `phone`: tutorial/phone (the Android platform): check and test only, no build.
# DIR...: just those lesson directories, each as its app.roc's platform says.
# Every run also checks the README of each of its lessons: the html and roc blocks are in the
# lesson's files and the "Next:" link names a folder with a README.md. A lesson fails when its
# check, test or build fails; the script runs all of them, lists the failures and exits 1.
# It needs `zig build boink`, the web hosts (`zig build`), the Blitz host for a Blitz lesson, the
# host objects of `zig build dvui-dev-host macos-linux` for a DVUI or macOS lesson
# and the plugin host (`zig build plugin-host`) for a lesson with a Build.roc, which it makes
# when they are not there. Run it capped: the ci steps `tutorial`, `tutorial-desktop`,
# `tutorial-dvui`, `tutorial-macos` and `tutorial-phone` do (scripts/ci.sh), or
#   scripts/job.sh medium --timeout 600 -- scripts/tutorial-check.sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
ROC=${ROC:-tools/roc/roc}
ZIG=${ZIG:-tools/zig/zig}
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
out=$root/.tmp/tutorial
mkdir -p "$TMPDIR" "$out"

arg=${1:-web}
case $arg in
	web) mapfile -t dirs < <(ls -d tutorial/{basics,web,routes,assets,data,templates,motion}/*/ 2>/dev/null | sort) ;;
	blitz|dvui|macos|phone) mapfile -t dirs < <(ls -d tutorial/"$arg"/*/ 2>/dev/null | sort) ;;
	*) dirs=("$@") ;;
esac
[ ${#dirs[@]} -gt 0 ] || { echo "tutorial-check: no lesson directories" >&2; exit 1; }

# kind DIR: how the lesson in DIR is built, by the platform of its app.roc.
kind() {
	if grep -q 'platforms/blitz/' "$1/app.roc"; then echo blitz
	elif grep -q 'platforms/dvui/' "$1/app.roc"; then echo dvui
	elif grep -q 'platforms/macos/' "$1/app.roc"; then echo macos
	elif grep -q 'platforms/android/' "$1/app.roc"; then echo phone
	else echo web
	fi
}

need_web= need_blitz= need_dvui= need_macos= need_plugin=
for d in "${dirs[@]}"; do
	d=${d%/}
	[ -f "$d/app.roc" ] || continue
	case $(kind "$d") in web) need_web=1 ;; blitz) need_blitz=1 ;; dvui) need_dvui=1 ;; macos) need_macos=1 ;; esac
	[ -f "$d/Build.roc" ] && need_plugin=1
done

[ -x zig-out/bin/boink ] || "$ZIG" build -Droc="$ROC" boink || exit 1
if [ -n "$need_web" ]; then
	[ -f platforms/web/targets/wasm32/host.wasm ] || "$ZIG" build -Droc="$ROC" || exit 1
fi
if [ -n "$need_blitz" ]; then
	ls platforms/blitz/targets/*/libhost.a > /dev/null 2>&1 || scripts/blitz.sh host || exit 1
fi
if [ -n "$need_dvui" ]; then
	[ -f zig-out/dvui-dev/host.o ] || "$ZIG" build -Droc="$ROC" dvui-dev-host || exit 1
fi
if [ -n "$need_macos" ]; then
	[ -f zig-out/macos-linux/libhost.a ] || "$ZIG" build -Droc="$ROC" macos-linux || exit 1
fi
if [ -n "$need_plugin" ]; then
	ls platforms/plugin/targets/*/libhost.a > /dev/null 2>&1 || "$ZIG" build -Droc="$ROC" plugin-host || exit 1
fi
boink=zig-out/bin/boink

# blitz_build DIR OUT NAME: the Blitz build of a lesson, a native executable, and its script on the
# headless harness (no window). Needs the Blitz host (scripts/blitz.sh host, heavy: a cargo build,
# about 5.5 GiB and 160 s cold; the ci step tutorial-desktop is in HEAVY_STEPS).
blitz_build() {
	"$boink" build --roc="$ROC" --opt=size --output="$2" "$1/app.roc" || return 1
	run_script "tests/tutorial/blitz/$3.txt" "$2" --boink-check --boink-ui
}

# linked_build DIR OUT HOST: the app as an archive, linked with a test host of this checkout. zig cc
# takes an archive by its extension.
linked_build() {
	"$boink" build --roc="$ROC" --target=x64glibc --opt=dev --output="$2.a" "$1/app.roc" &&
		"$ZIG" cc -target x86_64-linux-gnu -o "$2" "$3" "$2.a" -lm
}

dvui_build() {
	linked_build "$1" "$2" zig-out/dvui-dev/host.o || return 1
	run_script "tests/tutorial/dvui/$3.txt" "$2" --boink-test
}

macos_build() {
	linked_build "$1" "$2" zig-out/macos-linux/libhost.a || return 1
	local steps=tests/tutorial/macos/$3.steps
	[ -f "$steps" ] || { steps=$out/start.steps; echo start > "$steps"; }
	run_script "$steps" "$2"
}

# run_script SCRIPT EXE FLAGS...: EXE on SCRIPT in a directory of its own, so files that the app
# writes stay out of the checkout. The transcript is shown only when the run fails.
run_script() {
	local script=$1 exe=$2 log=$2.log
	shift 2
	[ -f "$script" ] || return 0
	echo "[tutorial] $script"
	rm -rf "$exe.run" && mkdir -p "$exe.run"
	(cd "$exe.run" && env HOME="$exe.run" XDG_DATA_HOME="$exe.run" timeout 60 "$exe" "$@" "$root/${script#"$root"/}") > "$log" 2>&1 || { tail -n 30 "$log"; return 1; }
}

# readmes DIR...: every fenced html or roc block of a lesson README is consecutive lines of a
# file of the lesson, subfolders included, not build output (indentation and blank lines aside),
# and every "Next:" link names a folder with a README.md.
readmes() {
	python3 -I - "$@" <<'PY'
import re, os, sys
bad = 0
norm = lambda x: [l.strip() for l in x.strip('\n').split('\n') if l.strip()]
for d in (a.rstrip('/') for a in sys.argv[1:]):
    r = d + '/README.md'
    if not os.path.isfile(r):
        print(f'{d}: no README.md', file=sys.stderr)
        bad = 1
        continue
    text = open(r, encoding='utf-8').read()
    files = []
    for top, subs, names in os.walk(d):
        subs[:] = [s for s in subs if s not in ('.boink', 'dist')]
        files += [norm(open(os.path.join(top, n), errors='replace').read()) for n in names if n != 'README.md']
    # These two lessons are about commands and show code of other places.
    exempt = re.search(r'/web/0[56]-[^/]*$', os.path.abspath(d))
    for lang, block in re.findall(r'```(\w*)\n(.*?)```', text, re.S):
        if lang not in ('html', 'roc') or exempt:
            continue
        b = norm(block)
        if not any(f[i:i + len(b)] == b for f in files for i in range(len(f) - len(b) + 1)):
            print(f'{r}: a {lang} block is not in the lesson files: {b[0] if b else "(empty)"}', file=sys.stderr)
            bad = 1
    for _, link in re.findall(r'^Next: \[(.*?)\]\((.*?)\)', text, re.M):
        if not os.path.isfile(os.path.join(d, link, 'README.md')):
            print(f'{r}: Next link {link} is not a folder with a README.md', file=sys.stderr)
            bad = 1
sys.exit(bad)
PY
}

fails=()
for d in "${dirs[@]}"; do
	d=${d%/}
	[ -f "$d/app.roc" ] || continue
	name=$(echo "${d#tutorial/}" | tr / -)
	k=$(kind "$d")
	echo "[tutorial] $d: boink check"
	if ! "$boink" check --roc="$ROC" "$d/app.roc"; then fails+=("$d (check)"); continue; fi
	if grep -rqs --include='*.boink' --include='*.roc' --exclude-dir=.boink --exclude-dir=dist '^expect' "$d"; then
		echo "[tutorial] $d: boink test"
		"$boink" test --roc="$ROC" "$d/app.roc" || { fails+=("$d (test)"); continue; }
	fi
	[ "$k" != phone ] || continue
	echo "[tutorial] $d: build"
	case $k in
	blitz | dvui | macos) "${k}_build" "$d" "$out/$name" "$(basename "$d")" || fails+=("$d (build or script)") ;;
	*)
		"$boink" build --roc="$ROC" --output="$out/$name.wasm" "$d/app.roc" || fails+=("$d (build)") ;;
	esac
done
echo "[tutorial] README blocks and links"
readmes "${dirs[@]}" || fails+=("README blocks or links")
if [ ${#fails[@]} -gt 0 ]; then
	echo "[tutorial] FAILED: ${fails[*]}" >&2
	exit 1
fi
echo "[tutorial] ${#dirs[@]} lessons ok"
