#!/usr/bin/env bash
# `scripts/ios.sh link` with a fake Xcode (tests/ios/fake_xcode.py): which libraries, licenses, files and Info.plist keys an app gets by
# the marks of its archive and by the options. Needs no Mac and no build. Run from the repository root.
set -euo pipefail
W=$(mktemp -d "${TMPDIR:-/tmp}/ios-link.XXXXXX")
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/files/pictures" "$W/sounds/deep"
for n in xcrun codesign plutil; do ln -s "$PWD/tests/ios/fake_xcode.py" "$W/bin/$n"; done
echo grey > "$W/files/pictures/grey.png"
printf 'a pack \216BkOpus\001' > "$W/sounds/deep/a.pack"
for n in host engine anim media packs audio opus gpu wgpu; do echo $n > "$W/$n.a"; done
export PATH=$W/bin:$PATH FAKE_LOG=$W/log FAKE_SWIFT=6.2 BOINK=/usr/bin/true
export IOS_HOST_LIB=$W/host.a IOS_ENGINE_LIB=$W/engine.a IOS_ANIM_LIB=$W/anim.a IOS_MEDIA_LIB=$W/media.a IOS_PACKS_LIB=$W/packs.a IOS_AUDIO_LIB=$W/audio.a IOS_OPUS_LIB=$W/opus.a IOS_GPU_LIB=$W/gpu.a IOS_WGPU_LIB=$W/wgpu.a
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
session = ["session"] if any("clang" in c and any(a.endswith("AudioSession.m") for a in c) for c in calls) else []
session += ["sockets"] if any("clang" in c and any(a.endswith("WebSockets.m") for a in c) for c in calls) else []
audio = [a for a in link if a == "AVFAudio"]
libs = [os.path.basename(a)[:-2] for a in link if a.startswith(work) and a.endswith(".a")]
notices = sorted(os.listdir(app + "/licenses")) if os.path.isdir(app + "/licenses") else []
print(" ".join(libs + audio + [a for a in clang if a.startswith("-D")] + session + notices))
PY
	)
	if [ "$got" = "$want" ]; then echo "ios link: $name: $got"; else echo "FAIL: ios link: $name: got '$got', want '$want'"; fail=1; fi
}
key() { # APP KEY WANT
	local got
	got=$(python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1] + "/Info.plist", "rb")).get(sys.argv[2]))' "$W/$1.app" "$2")
	[ "$got" = "$3" ] || { echo "FAIL: ios link: $1: $2 is $got, not $3"; fail=1; }
}

app plain 'boink:core.Host.log!' 'host engine anim boink.md'
for m in 'boink:core.TextRaster.media' 'boink:core.Saves.libmedia'; do
	app media "$m" 'host engine anim media -DBOINK_MEDIA boink.md' --assets "$W/sounds"
done
app files 'boink:core.Asset.open!.media' 'host engine anim packs media -DBOINK_MEDIA boink-packs.md boink.md' --assets "$W/sounds"
app gpu 'boink:core.GpuDevice.open!' 'host engine anim gpu wgpu -DBOINK_GPU boink.md wgpu-native.md'
app game $'boink:core.Asset.open!.media\nboink:core.GpuDevice.open!' 'host engine anim packs media gpu wgpu -DBOINK_MEDIA -DBOINK_GPU boink-packs.md boink.md wgpu-native.md' \
	--assets "$W/files" --orientation landscape --fullscreen
app sound $'boink:core.Asset.open!.media\nboink:core.Audio.open!.media' 'host engine anim opus audio packs media AVFAudio -DBOINK_AUDIO -DBOINK_MEDIA session boink-audio.md boink-opus.md boink-packs.md boink.md' --assets "$W/sounds"
app silent 'boink:core.Audio.open!.media' 'host engine anim audio media AVFAudio -DBOINK_AUDIO -DBOINK_MEDIA session boink-audio.md boink.md' --assets "$W/files"
app deaf 'boink:core.Host.log!' 'host engine anim boink.md' --assets "$W/sounds"
app talk 'boink:pf.WebSocket.connect!' 'host engine anim -DBOINK_SOCKETS sockets boink.md'
key plain NSAppTransportSecurity None
key plain NSLocalNetworkUsageDescription None
key talk NSAppTransportSecurity "{'NSAllowsLocalNetworking': True}"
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
if IOS_AUDIO_LIB=$W/none.a scripts/ios.sh link sim "$W/silent.in" "$W/bad.app" 2> "$W/err"; then echo "FAIL: ios link: a mixer without its library passed"; fail=1; fi
if IOS_PACKS_LIB=$W/none.a scripts/ios.sh link sim "$W/files.in" "$W/bad.app" 2> "$W/err"; then echo "FAIL: ios link: files without the library of packs passed"; fail=1; fi
if grep -rnE 'import (AVFAudio|AVFoundation)' platforms/ios/host --include=*.swift; then echo "FAIL: ios link: the host of each app is linked with AVFAudio"; fail=1; fi
if IOS_OPUS_LIB=$W/none.a scripts/ios.sh link sim "$W/sound.in" "$W/bad.app" --assets "$W/sounds" 2> "$W/err"; then echo "FAIL: ios link: Opus sounds without the library passed"; fail=1; fi
grep -q 'none.a is missing' "$W/err" || { echo "FAIL: ios link: no message about the library for Opus sounds"; fail=1; }

# A release bundle has no libwgpu_native.a: the first app with the GPU downloads the zip of its slice, and only one with the pinned hash.
kit=$W/kit cache=$W/cache/boink/wgpu-native
mkdir -p "$kit/app/licenses" "$kit/lib/ios-arm64-simulator" "$W/zip/lib"
cp scripts/ios.sh "$kit/"
cp platforms/ios/host/Live/{Info.plist,Libraries.c} "$kit/app/"
cp -R platforms/ios/host/Assets.xcassets "$kit/app/"
echo 6.2 > "$kit/swift-version"
for f in boink wgpu-native; do echo text > "$kit/app/licenses/$f.md"; done
echo fetched > "$W/zip/lib/libwgpu_native.a"
python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1], "w").write(sys.argv[2], "lib/libwgpu_native.a")' "$W/fake.zip" "$W/zip/lib/libwgpu_native.a"
cat > "$W/bin/curl" <<'SH'
#!/bin/sh
echo "$*" >> "$FAKE_CURL"
while [ "$1" != -o ]; do shift; done
[ -n "$FAKE_ZIP" ] && cp "$FAKE_ZIP" "$2"
SH
chmod +x "$W/bin/curl"
export FAKE_CURL=$W/curl.log
fetch() { env -u IOS_WGPU_LIB XDG_CACHE_HOME="$W/cache" FAKE_ZIP="$1" bash "$kit/ios.sh" link sim "$W/$2.in" "$W/fetch.app" > /dev/null 2> "$W/err"; }
bad() { echo "FAIL: ios link: $*"; fail=1; }
: > "$FAKE_CURL"
fetch "$W/fake.zip" plain && [ ! -s "$FAKE_CURL" ] || bad "an app without the GPU downloads, or does not link: $(cat "$W/err")"
if fetch "" gpu; then bad "a failed download passed"; fi
grep -q IOS_WGPU_LIB "$W/err" || bad "the message of a failed download does not name IOS_WGPU_LIB"
if fetch "$W/fake.zip" gpu; then bad "a zip with another hash passed"; fi
grep -q 'it is not used' "$W/err" || bad "the message does not say that the hash is another one"
[ -z "$(ls -A "$cache")" ] || bad "a refused zip leaves files: $(ls -A "$cache")"
# The same script with the hash of the fake zip.
sum=$(shasum -a 256 "$W/fake.zip" | cut -d ' ' -f 1)
sed -i.old "s/\(simulator-release.zip sum=\)[0-9a-f]*/\1$sum/" "$kit/ios.sh"
: > "$FAKE_CURL"
for n in 1 2; do fetch "$W/fake.zip" gpu || bad "the link with the fetched library: $(cat "$W/err")"; done
[ "$(wc -l < "$FAKE_CURL" | tr -d ' ')" = 1 ] || bad "two links do not download one time: $(cat "$FAKE_CURL")"
[ "$(cat "$cache/$sum/libwgpu_native.a")" = fetched ] && [ "$(ls -A "$cache")" = "$sum" ] || bad "the cache is $(ls -A "$cache")"
grep -q "$cache/$sum/libwgpu_native.a" "$FAKE_LOG" || bad "the fetched library is not linked"
base=$(sed -n 's/^WGPU_ZIPS=//p' scripts/ios.sh)
for z in $(grep -o 'wgpu-ios-[a-z0-9-]*release.zip' scripts/ios.sh | sort -u); do
	grep -qF "\"$base/$z\"" build.zig.zon || bad "build.zig.zon does not pin $base/$z"
done
[ $fail = 1 ] || echo "ios link: wgpu-native is downloaded once, for an app with the GPU, and only with the pinned hash"
exit $fail
