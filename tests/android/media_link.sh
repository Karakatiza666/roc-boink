#!/bin/sh
# tests/android/media_link.sh APK_SH NDK ABI MEDIA_A PACKS_A AUDIO_A OPUS_A WORK
# apk.sh with small apps of core, linked by the real NDK: an app has libboink_packs and its license only when it opens
# assets, libboink_audio only when it opens the mixer, and the decoder of Opus sounds only when it does and a file of
# ASSETS has such a sound. What an app does not have changes no byte of its library.
set -eu
apk=$1 ndk=$2 abi=$3 media=$4 packs=$5 audio=$6 opus=$7 work=$8
for bin in "$ndk"/toolchains/llvm/prebuilt/*/bin; do break; done
case $abi in arm64-v8a) triple=aarch64-linux-android bti=-mbranch-protection=standard ;; *) triple=x86_64-linux-android bti= ;; esac
rm -rf "$work"
mkdir -p "$work/lib" "$work/packs/deep" "$work/sounds/deep"
cc() { "$bin/${triple}29-clang" $bti -fPIC -c -o "$work/$1.o" "$work/$1.c"; rm -f "$work/lib/$2"; "$bin/llvm-ar" rcs "$work/lib/$2" "$work/$1.o"; }
echo 'extern const void *const boink_media_api; const void *engine(void) { return &boink_media_api; }' > "$work/engine.c"
echo 'const void *engine(void); const char *app(void); int JNI_OnLoad(void) { return engine() != 0 && app() != 0; }' > "$work/jni.c"
echo 'const char *app(void) { return "boink:core.Saves.libmedia"; }' > "$work/saves.c"
echo 'const char *app(void) { return "boink:core.Asset.open!.media"; }' > "$work/files.c"
echo 'const char *app(void) { return "boink:core.Audio.open!.media"; }' > "$work/mixer.c"
echo 'const char *app(void) { return "boink:core.Asset.open!.media boink:core.Audio.open!.media"; }' > "$work/game.c"
cc engine libboink_engine.a
cc jni libboink_jni.a
cc saves saves.a
cc files files.a
cc mixer mixer.a
cc game game.a
cp "$media" "$work/lib/libboink_media.a"
printf 'a pack' > "$work/packs/deep/a.pack"
printf 'a pack \216BkOpus\001' > "$work/sounds/deep/a.pack"

fail() { echo "media_link: FAIL $abi: $1" >&2; exit 1; }
# The app $1 with the assets $2, made in $work/out/NAME.
link() { # app assets name
	out=$work/out/$3
	ASSETS=$2 ANDROID_NDK_HOME=$ndk sh "$apk" link "$abi" "$work/lib/libboink_engine.a" "$work/lib/libboink_jni.a" "$work/lib/$1.a" "$out" || return 1
	mkdir -p "$out/jni/$abi"
	cp "$out/stripped/libboink_app.so" "$out/jni/$abi/"
	ASSETS=$2 sh "$apk" gpu-lib "$abi" "$work/lib/$1.a" "$out/jni"
}
# The licenses of the APK, with a Gradle that does nothing.
assemble() { # assets name
	ASSETS=$1 GRADLE=true sh "$apk" assemble "$work/out/$2/jni" "$abi" "$work/out/$2/build"
}
refused() { # app assets name part text
	if link "$1" "$2" "$3" 2> "$work/log"; then fail "a link without libboink_$4.a passes"; fi
	grep -q "$5: no .*/libboink_$4.a" "$work/log" || fail "the message without libboink_$4.a: $(cat "$work/log")"
}
# The app $1 has the libraries $2.. and no others, and their licenses. A stripped library has no names, so the marks of
# the tables tell, and AAudio, which only the sound device opens.
expect() { # name parts
	app=$1 so=$work/out/$1/stripped/libboink_app.so notes=$work/out/$1/build/license-assets/licenses
	shift
	for part in packs audio opus; do
		case " $* " in *" $part "*) want=yes ;; *) want=no ;; esac
		got=no; if LC_ALL=C grep -aqF "boink:libboink_$part" "$so"; then got=yes; fi
		[ $got = $want ] || fail "$app has libboink_$part: $got, want $want"
		got=no; if [ -s "$notes/boink-$part.md" ]; then got=yes; fi
		[ $got = $want ] || fail "$app has the license of libboink_$part: $got, want $want"
	done
	case " $* " in *" audio "*) want=yes ;; *) want=no ;; esac
	got=no; if LC_ALL=C grep -aqi 'aaudio' "$so"; then got=yes; fi
	[ $got = $want ] || fail "$app names AAudio: $got, want $want"
	[ ! -e "$notes/boink-media.md" ] || fail "$app has a license list for libboink_media, which has only our own code"
	[ -z "$bti" ] || "$bin/llvm-readelf" -n "$so" | grep -q BTI || fail "$app: an object of the libraries has no BTI property"
}
same() { cmp "$work/out/$1/stripped/libboink_app.so" "$work/out/$2/stripped/libboink_app.so" || fail "$3"; }

link saves "" saves
refused files "" missing packs 'calls Asset.open!'
cp "$packs" "$work/lib/libboink_packs.a"
link files "$work/sounds" files
refused game "" missing audio 'calls Audio.open!'
cp "$audio" "$work/lib/libboink_audio.a"
refused game "$work/sounds" missing opus 'has Opus sounds'
cp "$opus" "$work/lib/libboink_opus.a"
link saves "$work/sounds" saves-sounds
link mixer "$work/packs" mixer
link game "" plain 2> "$work/log"
grep -q 'the APK has none: set ASSETS' "$work/log" || fail "no note about an app that opens assets and has none"
(export BOINK_DEV=1; link game "" plain 2> "$work/log")
[ ! -s "$work/log" ] || fail "a note in boink dev: $(cat "$work/log")"
link game "$work/packs" packs
link game "$work/sounds" sounds
same saves saves-sounds "libraries that an app does not need change it"
same plain packs "assets without an Opus sound change the library"
assemble "" saves
assemble "$work/sounds" saves-sounds
assemble "$work/sounds" files
assemble "$work/packs" mixer
assemble "$work/packs" packs
assemble "$work/sounds" sounds
expect saves
expect saves-sounds
expect files packs
expect mixer audio
expect packs packs audio
expect sounds packs audio opus
grep -q 'Xiph.Org' "$work/out/sounds/build/license-assets/licenses/boink-opus.md" || fail "the license of the decoder has no name of its authors"
if assemble "$work/sounds" packs 2> "$work/log"; then fail "an APK with Opus sounds and no decoder passes"; fi
grep -q 'linked without their decoder' "$work/log" || fail "the message of an APK with no decoder: $(cat "$work/log")"
size() { wc -c < "$work/out/$1/stripped/libboink_app.so" | tr -d ' '; }
echo "media_link: $abi: pass; the library has $(size saves) bytes with saves, $(size files) with files, $(size mixer) with a mixer, $(size packs) with both, $(size sounds) with an Opus sound too"
