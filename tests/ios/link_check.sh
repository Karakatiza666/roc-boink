#!/usr/bin/env bash
# `scripts/ios.sh link` with a fake Xcode (tests/ios/fake_xcode.py): which libraries, licenses, files and Info.plist keys an app gets by
# the marks of its archive and by the options. Needs no Mac and no build. Run from the repository root.
set -euo pipefail
W=$(mktemp -d "${TMPDIR:-/tmp}/ios-link.XXXXXX")
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/files/pictures"
for n in xcrun codesign plutil; do ln -s "$PWD/tests/ios/fake_xcode.py" "$W/bin/$n"; done
echo grey > "$W/files/pictures/grey.png"
for n in host engine anim media gpu wgpu; do echo $n > "$W/$n.a"; done
export PATH=$W/bin:$PATH FAKE_LOG=$W/log FAKE_SWIFT=6.2 BOINK=/usr/bin/true
export IOS_HOST_LIB=$W/host.a IOS_ENGINE_LIB=$W/engine.a IOS_ANIM_LIB=$W/anim.a IOS_MEDIA_LIB=$W/media.a IOS_GPU_LIB=$W/gpu.a IOS_WGPU_LIB=$W/wgpu.a
mkdir -p zig-out/ios
[ -f zig-out/ios/wgpu-native.md ] || { echo "the licenses of wgpu-native" > zig-out/ios/wgpu-native.md; trap 'rm -rf "$W" zig-out/ios/wgpu-native.md' EXIT; }

fail=0
# app NAME MARKS WANT [options]: links an archive with MARKS. WANT: the libraries of the link, the defines and the licenses.
app() {
	local name=$1 marks=$2 want=$3 got
	shift 3
	printf '!<arch>\n%s\n' "$marks" > "$W/$name.in"
	: > "$FAKE_LOG"
	scripts/ios.sh link sim "$W/$name.in" "$W/$name.app" "$@" > /dev/null
	got=$(python3 -I - "$FAKE_LOG" "$W" "$W/$name.app" <<'PY'
import json, os, sys
log, work, app = sys.argv[1:]
calls = [json.loads(l) for l in open(log)]
link = next(c for c in calls if "swiftc" in c)
clang = next(c for c in calls if "clang" in c)
libs = [os.path.basename(a)[:-2] for a in link if a.startswith(work) and a.endswith(".a")]
notices = sorted(os.listdir(app + "/licenses")) if os.path.isdir(app + "/licenses") else []
print(" ".join(libs + [a for a in clang if a.startswith("-D")] + notices))
PY
	)
	if [ "$got" = "$want" ]; then echo "ios link: $name: $got"; else echo "FAIL: ios link: $name: got '$got', want '$want'"; fail=1; fi
}
key() { # APP KEY WANT
	local got
	got=$(python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1] + "/Info.plist", "rb")).get(sys.argv[2]))' "$W/$1.app" "$2")
	[ "$got" = "$3" ] || { echo "FAIL: ios link: $1: $2 is $got, not $3"; fail=1; }
}

app plain 'boink:core.Host.log!' 'host engine anim'
for m in 'boink:core.Asset.open!.media' 'boink:core.TextRaster.media' 'boink:core.Audio.open!.media' 'boink:core.Saves.libmedia'; do
	app media "$m" 'host engine anim media -DBOINK_MEDIA boink-media.md'
done
app gpu 'boink:core.GpuDevice.open!' 'host engine anim gpu wgpu -DBOINK_GPU wgpu-native.md'
app game $'boink:core.Asset.open!.media\nboink:core.GpuDevice.open!' 'host engine anim media gpu wgpu -DBOINK_MEDIA -DBOINK_GPU boink-media.md wgpu-native.md' \
	--assets "$W/files" --orientation landscape --fullscreen
key plain BoinkFullscreen None
key plain UISupportedInterfaceOrientations "['UIInterfaceOrientationPortrait', 'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight']"
key game BoinkFullscreen True
key game UISupportedInterfaceOrientations "['UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight']"
cmp "$W/files/pictures/grey.png" "$W/game.app/assets/pictures/grey.png" || fail=1
[ ! -e "$W/plain.app/assets" ] || { echo "FAIL: ios link: an app without --assets has the folder"; fail=1; }
# Refused options, and a library that is not there.
for bad in "--orientation up" "--assets $W/none"; do
	# shellcheck disable=SC2086
	if scripts/ios.sh link sim "$W/plain.in" "$W/bad.app" $bad 2> /dev/null; then echo "FAIL: ios link: $bad passed"; fail=1; fi
done
if IOS_GPU_LIB=$W/none.a scripts/ios.sh link sim "$W/gpu.in" "$W/bad.app" 2> "$W/err"; then echo "FAIL: ios link: a GPU app without the library passed"; fail=1; fi
grep -q 'zig build -Dgpu ios-wgpu' "$W/err" || { echo "FAIL: ios link: the message does not name the build"; fail=1; }
exit $fail
