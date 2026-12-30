#!/bin/sh
# tests/android/opus_link.sh APK_SH NDK ABI MEDIA_A OPUS_A WORK
# apk.sh with a small app of core Audio, linked by the real NDK: the decoder of Opus sounds and its license are in the
# app when a file of ASSETS has such a sound, and without one the library is the same as with no ASSETS at all.
set -eu
apk=$1 ndk=$2 abi=$3 media=$4 opus=$5 work=$6
for bin in "$ndk"/toolchains/llvm/prebuilt/*/bin; do break; done
case $abi in arm64-v8a) triple=aarch64-linux-android bti=-mbranch-protection=standard ;; *) triple=x86_64-linux-android bti= ;; esac
rm -rf "$work"
mkdir -p "$work/lib" "$work/none/deep" "$work/sound/deep"
cc() { "$bin/${triple}29-clang" $bti -fPIC -c -o "$work/$1.o" "$work/$1.c"; rm -f "$work/lib/$2"; "$bin/llvm-ar" rcs "$work/lib/$2" "$work/$1.o"; }
echo 'extern const void *const boink_media_api; const void *engine(void) { return &boink_media_api; }' > "$work/engine.c"
echo 'const void *engine(void); const char *app(void); int JNI_OnLoad(void) { return engine() != 0 && app() != 0; }' > "$work/jni.c"
echo 'const char *app(void) { return "boink:core.Audio.open!.media"; }' > "$work/app.c"
cc engine libboink_engine.a
cc jni libboink_jni.a
cc app app.a
cp "$media" "$work/lib/libboink_media.a"
printf 'a pack' > "$work/none/deep/a.pack"
printf 'a pack \216BkOpus\001' > "$work/sound/deep/a.pack"

fail() { echo "opus_link: FAIL $abi: $1" >&2; exit 1; }
# The app with the assets $1, made in $work/out/NAME.
link() { # assets name
	out=$work/out/$2
	ASSETS=$1 ANDROID_NDK_HOME=$ndk sh "$apk" link "$abi" "$work/lib/libboink_engine.a" "$work/lib/libboink_jni.a" "$work/lib/app.a" "$out" || return 1
	mkdir -p "$out/jni/$abi"
	cp "$out/stripped/libboink_app.so" "$out/jni/$abi/"
	ASSETS=$1 sh "$apk" gpu-lib "$abi" "$work/lib/app.a" "$out/jni"
}
# The licenses of the APK, with a Gradle that does nothing.
assemble() { # assets name
	ASSETS=$1 GRADLE=true sh "$apk" assemble "$work/out/$2/jni" "$abi" "$work/out/$2/build"
}
has() { LC_ALL=C grep -aqF 'boink:libboink_opus' "$work/out/$1/stripped/libboink_app.so"; }

link "" plain
if link "$work/sound" missing 2> "$work/log"; then fail "a link without libboink_opus.a passes"; fi
grep -q 'has Opus sounds: no .*/libboink_opus.a' "$work/log" || fail "the message without libboink_opus.a: $(cat "$work/log")"
cp "$opus" "$work/lib/libboink_opus.a"
link "$work/none" none
link "$work/sound" sound
if has plain || has none; then fail "an app without Opus sounds has the decoder"; fi
has sound || fail "an app with an Opus sound has no decoder"
if [ -n "$bti" ]; then
	for app in plain sound; do
		"$bin/llvm-readelf" -n "$work/out/$app/stripped/libboink_app.so" | grep -q BTI || fail "$app: an object of the libraries has no BTI property"
	done
fi
cmp "$work/out/plain/stripped/libboink_app.so" "$work/out/none/stripped/libboink_app.so" || fail "assets without an Opus sound change the library"
assemble "$work/none" none
assemble "$work/sound" sound
[ ! -e "$work/out/none/build/license-assets/licenses/boink-opus.md" ] || fail "an app without Opus sounds has the license of the decoder"
grep -q 'Xiph.Org' "$work/out/sound/build/license-assets/licenses/boink-opus.md" || fail "no license of the decoder"
if assemble "$work/sound" none 2> "$work/log"; then fail "an APK with Opus sounds and no decoder passes"; fi
grep -q 'linked without their decoder' "$work/log" || fail "the message of an APK with no decoder: $(cat "$work/log")"
size() { wc -c < "$work/out/$1/stripped/libboink_app.so" | tr -d ' '; }
echo "opus_link: $abi: pass; the library has $(size none) bytes without Opus sounds, $(size sound) with one"
