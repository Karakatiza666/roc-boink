#!/usr/bin/env bash
# Check and build every lesson app of the tutorial (tutorial/README.md).
#
#   scripts/tutorial-check.sh [web|desktop|phone|DIR...]
#
# No argument or `web`: each lesson folder NN-*/ of tutorial/basics, web, routes, assets, data,
# templates and motion with an app.roc gets `boink check`, `boink test` when a .boink or .roc file
# of it has an `expect`, then `boink build` into .tmp/tutorial/ (a web lesson ends as a wasm file).
# `desktop`: tutorial/desktop the same, on the Blitz platform (see desktop_build).
# `phone`: tutorial/phone (the Android platform): check and test only, no build.
# DIR...: just those lesson directories, each as its app.roc's platform says.
# Every run also checks the README of each of its lessons: the html and roc blocks are in the
# lesson's files and the "Next:" link names a folder with a README.md. A lesson fails when its
# check, test or build fails; the script runs all of them, lists the failures and exits 1.
# It needs `zig build boink`, the web hosts (`zig build`), the Blitz host for a desktop lesson
# and the plugin host (`zig build plugin-host`) for a lesson with a Build.roc, which it makes
# when they are not there. Run it capped: the ci steps `tutorial`, `tutorial-desktop` and
# `tutorial-phone` do (scripts/ci.sh), or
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
	desktop) mapfile -t dirs < <(ls -d tutorial/desktop/*/ 2>/dev/null | sort) ;;
	phone) mapfile -t dirs < <(ls -d tutorial/phone/*/ 2>/dev/null | sort) ;;
	*) dirs=("$@") ;;
esac
[ ${#dirs[@]} -gt 0 ] || { echo "tutorial-check: no lesson directories" >&2; exit 1; }

# kind DIR: how the lesson in DIR is built, by the platform of its app.roc.
kind() {
	if grep -q 'platforms/blitz/' "$1/app.roc"; then echo desktop
	elif grep -q 'platforms/android/' "$1/app.roc"; then echo phone
	else echo web
	fi
}

need_web= need_blitz= need_plugin=
for d in "${dirs[@]}"; do
	d=${d%/}
	[ -f "$d/app.roc" ] || continue
	case $(kind "$d") in web) need_web=1 ;; desktop) need_blitz=1 ;; esac
	[ -f "$d/Build.roc" ] && need_plugin=1
done

[ -x zig-out/bin/boink ] || "$ZIG" build -Droc="$ROC" boink || exit 1
if [ -n "$need_web" ]; then
	[ -f platforms/web/targets/wasm32/host.wasm ] || "$ZIG" build -Droc="$ROC" || exit 1
fi
if [ -n "$need_blitz" ]; then
	ls platforms/blitz/targets/*/libhost.a > /dev/null 2>&1 || scripts/blitz.sh host || exit 1
fi
if [ -n "$need_plugin" ]; then
	ls platforms/plugin/targets/*/libhost.a > /dev/null 2>&1 || "$ZIG" build -Droc="$ROC" plugin-host || exit 1
fi
boink=zig-out/bin/boink

# desktop_build DIR OUT: the Blitz build of a desktop lesson: the app as a native executable
# (never run here: it would open a window). Needs the Blitz host (scripts/blitz.sh host, heavy:
# a cargo build, about 5.5 GiB and 160 s cold; the ci step tutorial-desktop is in HEAVY_STEPS).
desktop_build() {
	"$boink" build --roc="$ROC" --opt=size --output="$2" "$1/app.roc"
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
	if [ "$k" = desktop ]; then
		desktop_build "$d" "$out/$name" || fails+=("$d (build)")
	else
		"$boink" build --roc="$ROC" --output="$out/$name.wasm" "$d/app.roc" || fails+=("$d (build)")
	fi
done
echo "[tutorial] README blocks and links"
readmes "${dirs[@]}" || fails+=("README blocks or links")
if [ ${#fails[@]} -gt 0 ]; then
	echo "[tutorial] FAILED: ${fails[*]}" >&2
	exit 1
fi
echo "[tutorial] ${#dirs[@]} lessons ok"
