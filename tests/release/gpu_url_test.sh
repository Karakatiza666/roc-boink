#!/usr/bin/env bash
# A GPU app that uses only the release: its header has the URLs of `core`, `html` and the platform, and
# boink is that of the release. On DVUI and on Blitz it opens the GPU device, draws the cube of
# tests/spec/CubePage.roc into a texture and reads the pixel in the middle back. The near face is red, so
# `center red` in the page proves the device, the picture and its depth test.
#
# Usage: tests/release/gpu_url_test.sh RELEASE_DIR [WORK]
#   RELEASE_DIR: a release with roc-boink-blitz, roc-boink-dvui-platform and the boink archive of x86_64
#   Linux (scripts/release-platforms.sh check, or `gpu`). ROC: the roc (default tools/roc/roc).
# The GPU is SwiftShader of the headless shell. No window and no display.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -euo pipefail
shopt -s inherit_errexit
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"
[ $# -ge 1 ] && [ -f "$1/urls.txt" ] || { echo "usage: gpu_url_test.sh RELEASE_DIR [WORK]" >&2; exit 2; }
rel=$(cd "$1" && pwd) w=${2:-.tmp/gpu-url}
roc=$(realpath "${ROC:-tools/roc/roc}")
. scripts/release-lib.sh
die() { echo "gpu-url: $*" >&2; exit 1; }
icd=$(ls "$root"/tools/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-linux64/vk_swiftshader_icd.json 2> /dev/null | tail -n 1)
[ -n "$icd" ] || die "no SwiftShader (scripts/fetch-tools.sh)"

rm -rf "$w"
mkdir -p "$w"/{bin,boink,serve,app,played}
w=$(cd "$w" && pwd)
# A copy or a hard link: a link by name would give the build the path of the checkout.
ln "$roc" "$w/bin/roc" 2> /dev/null || cp "$roc" "$w/bin/roc"
version=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$rel/manifest.json")
tar -xzf "$rel/boink-$version-x86_64-linux.tar.gz" -C "$w/boink"
serve_pid=
trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true' EXIT
serve_dir "$rel" "$w/serve"
RELEASE_NO_SEED=1 new_home "$w/home"
fetch_all "$w/home" "$w/serve" "$rel"
kill "$serve_pid" && serve_pid=

cp tests/spec/CubePage.roc "$w/app/"
app() { # NAME PLATFORM SOURCE: SOURCE with a header of release URLs
	{
		printf 'app [Model, main] {\n\tcore: "%s",\n\thtml: "%s",\n\tpf: platform "%s",\n}\n' "$(url_of roc-boink-core "$rel")" "$(url_of roc-boink-html "$rel")" "$(url_of "$2" "$rel")"
		sed '1,/^}/d' "$3"
	} > "$w/app/$1.roc"
}
app blitz roc-boink-blitz tests/spec/gpu_cube.roc
app dvui roc-boink-dvui-platform tests/spec/gpu_cube_dvui.roc
# The spec host gives the app a window. A real app needs its own, or it ends before the first step.
python3 -I - "$w/app/dvui.roc" <<'PY'
import sys
s, old = open(sys.argv[1]).read(), '\t\t"column",\n\t\t[],\n'
assert s.count(old) == 1, "the view of gpu_cube_dvui.roc has another root"
open(sys.argv[1], "w").write(s.replace(old, '\t\t"window",\n\t\t[attr("title", "Cube"), attr("size", "400 500")],\n'))
PY

fails=0
# run NAME FLAG STEPS: build the app, move the result to another folder, and play STEPS there.
run() {
	local name=$1 log=$w/$1.log code=0
	mkdir "$w/$name"
	if ! (cd "$w/app" && env -i PATH="$w/bin:$w/boink/bin:/usr/bin:/bin" HOME="$w/home" LANG=C.UTF-8 timeout 400 boink build --output="../$name/cube" "$name.roc") > "$log" 2>&1; then
		tail -n 40 "$log"
		echo "FAIL gpu-url: $name does not build from the release URLs"
		fails=$((fails + 1))
		return
	fi
	mv "$w/$name" "$w/played/$name"
	printf '%s\n' "$3" > "$w/$name.steps"
	(cd / && env -i PATH=/usr/bin:/bin HOME="$w/home" VK_ICD_FILENAMES="$icd" BOINK_GPU_FALLBACK=1 SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy \
		timeout -k 5 120 "$w/played/$name/cube" "$2" "$w/$name.steps") > "$log" 2>&1 || code=$?
	# DVUI also says `passed: 0 events` when the app ended before the steps.
	if [ $code = 0 ] && ! grep -qiE '^fail|^passed: 0 events' "$log"; then
		echo "PASS gpu-url: $name opens the GPU device and draws the cube"
	else
		tail -n 25 "$log"
		echo "FAIL gpu-url: $name: exit $code, want the text \"center red\""
		fails=$((fails + 1))
	fi
}
run dvui --input $'until 60000 expect count #picture 1\nclick #picture\nuntil 30000 expect text #seen "center red"'
# A frame comes with each `advance`.
run blitz --boink-ui $'size 640 480\nuntil 60000 expect count "#picture" 1\nclick #picture\n'"$(for _ in 1 2 3 4 5 6 7 8 9 10; do printf 'advance 100\nwait 100\n'; done)"$'\nuntil 20000 expect text "#seen" "center red"'
[ $fails = 0 ] || die "$fails failed (work in $w)"
