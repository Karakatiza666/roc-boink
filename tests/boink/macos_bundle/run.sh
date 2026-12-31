#!/usr/bin/env bash
# `boink bundle` (zig/boink/src/macapp.zig) with stand-ins: a `roc` that writes a fake program
# to --output, and `sips`, `iconutil` and `codesign` on PATH that log their words.
# BOINK_BUNDLE_TEST lets the command run off a Mac. What the real tools make of the bundle is
# checked on a Mac only (scripts/macos-release.sh bundle-cli).
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$1 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/bin" "$work/proj/assets/icons" "$work/gpu"
work=$(cd "$work" && pwd)
export LOG=$work/log
fail=0
bad() { printf 'FAIL %s\n' "$*"; fail=1; }

# FAKE_EXIT: roc's exit. FAKE_PROGRAM: what the program holds; `none`: roc writes no program.
cat > "$work/bin/roc" <<'SH'
#!/bin/sh
echo "roc $*" >> "$LOG"
for a in "$@"; do case $a in --output=*) out=${a#--output=} ;; esac; done
[ "${FAKE_PROGRAM-}" = none ] || { printf '\317\372\355\376 %s' "${FAKE_PROGRAM-}" > "$out"; chmod +x "$out"; }
echo "0 errors and 0 warnings found in 1 ms"
exit "${FAKE_EXIT:-0}"
SH
cat > "$work/bin/sips" <<'SH'
#!/bin/sh
# -z H W IN --out OUT
echo "sips $2x$3 $(basename "$6")" >> "$LOG"
echo "$2x$3" > "$6"
echo "noise on stdout"
SH
cat > "$work/bin/iconutil" <<'SH'
#!/bin/sh
# -c icns SET -o OUT
{ echo icns; ls "$3"; } > "$5"
SH
cat > "$work/bin/codesign" <<'SH'
#!/bin/sh
echo "codesign $*" >> "$LOG"
exit "${FAKE_SIGN_EXIT:-0}"
SH
chmod +x "$work"/bin/*

url=https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-macos-3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst
app() { printf 'app [Model, main] {\n\tpf: platform "%s",\n}\n\nmain = App.{ init!, view, ops }\n' "$1"; }
cd "$work/proj" || exit 1
app "$url" > app.roc
printf '\211PNG fake' > assets/icon.png
echo one > assets/icons/one.svg
echo outside > "$work/outside.txt"
ln -s "$work/outside.txt" assets/linked.txt

# run ARGS...: `boink bundle` with the stand-ins; $got and $status.
run() {
	: > "$LOG"
	got=$(PATH=$work/bin:$PATH BOINK_BUNDLE_TEST=1 timeout 60 "$boink" bundle --roc="$work/bin/roc" "$@" 2>&1)
	status=$?
}
expect() { # status text what
	[ $status -eq "$1" ] || bad "$3: exit $status, want $1: $got"
	case $got in *"$2"*) ;; *) bad "$3: no \"$2\" in: $got" ;; esac
}
tree() { (cd "$1" && find . -mindepth 1 | LC_ALL=C sort); }
same() { # want got what
	[ "$1" = "$2" ] || { bad "$3"; diff <(printf '%s\n' "$1") <(printf '%s\n' "$2"); }
}
no_partial() { [ -z "$(find . -maxdepth 1 -name '.*.partial-*')" ] || bad "$1: a .partial directory is left"; }
plist() { # app, a Python expression of the dict p
	python3 -I -c 'import plistlib,sys; p=plistlib.load(open(sys.argv[1],"rb")); print(eval(sys.argv[2]))' "$1/Contents/Info.plist" "$2"
}

# 1. Everything: a name with a space and `&`, assets with a link, the icon, a URL scheme.
run --name='Field & Notes' --version=2.1.0 --build=42 --url-scheme=notes
expect 0 "boink: Field & Notes.app (dev.boink.Field---Notes, version 2.1.0, build 42; ad-hoc signature)" full
case $got in *"noise on stdout"*) bad "full: the tools' stdout is shown" ;; esac
app_dir="Field & Notes.app"
same "./Contents
./Contents/Info.plist
./Contents/MacOS
./Contents/MacOS/Field & Notes
./Contents/Resources
./Contents/Resources/AppIcon.icns
./Contents/Resources/assets
./Contents/Resources/assets/icon.png
./Contents/Resources/assets/icons
./Contents/Resources/assets/icons/one.svg
./Contents/Resources/assets/linked.txt" "$(tree "$app_dir")" "full: the files of the bundle"
[ -x "$app_dir/Contents/MacOS/Field & Notes" ] || bad "full: the program is not executable"
[ ! -L "$app_dir/Contents/Resources/assets/linked.txt" ] && [ "$(cat "$app_dir/Contents/Resources/assets/linked.txt")" = outside ] || bad "full: a linked asset is not a copy"
want="{'CFBundleExecutable': 'Field & Notes', 'CFBundleIdentifier': 'dev.boink.Field---Notes', 'CFBundleName': 'Field & Notes', 'CFBundleIconFile': 'AppIcon', 'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': '2.1.0', 'CFBundleVersion': '42', 'LSMinimumSystemVersion': '15.0', 'NSHighResolutionCapable': True, 'BoinkBundle': True, 'CFBundleURLTypes': [{'CFBundleURLName': 'dev.boink.Field---Notes', 'CFBundleURLSchemes': ['notes']}]}"
same "$want" "$(plist "$app_dir" p)" "full: Info.plist"
same "icns
icon_128x128.png
icon_128x128@2x.png
icon_16x16.png
icon_16x16@2x.png
icon_256x256.png
icon_256x256@2x.png
icon_32x32.png
icon_32x32@2x.png
icon_512x512.png
icon_512x512@2x.png" "$(cat "$app_dir/Contents/Resources/AppIcon.icns")" "full: the sizes of the icon"
grep -qx 'sips 1024x1024 icon_512x512@2x.png' "$LOG" || bad "full: no 1024 px icon"
same "codesign --force --sign - .Field & Notes.app.partial-0/Field & Notes.app" "$(grep '^codesign' "$LOG")" "full: the signature"
grep -q '^roc build .*app.roc --output=.Field & Notes.app.partial-0/Field & Notes.app/Contents/MacOS/Field & Notes$' "$LOG" || bad "full: roc's words: $(grep ^roc "$LOG")"
grep -q -- '--url-scheme\|--version\|--name' "$LOG" && bad "full: roc got an option of bundle"
no_partial full

# 2. Again: its own bundle is replaced, with no file of the earlier one.
touch "$app_dir/Contents/earlier"
run --name='Field & Notes'
expect 0 "version 1.0, build 1" replace
[ ! -e "$app_dir/Contents/earlier" ] || bad "replace: a file of the earlier bundle is left"
no_partial replace

# 3. A failed build, signature or missing program: the earlier bundle stays.
before=$(find "$app_dir" -type f -exec cksum {} + | LC_ALL=C sort)
FAKE_SIGN_EXIT=1 run --name='Field & Notes' --version=3; expect 2 "codesign failed" "codesign fails"
FAKE_EXIT=1 run --name='Field & Notes' --version=3; expect 1 "" "the build fails"
FAKE_PROGRAM=none run --name='Field & Notes' --version=3; expect 2 "boink build made no program" "no program"
same "$before" "$(find "$app_dir" -type f -exec cksum {} + | LC_ALL=C sort)" "failures: the earlier bundle changed"
no_partial failures
FAKE_EXIT=1 run --name=Fresh; [ ! -e Fresh.app ] || bad "the build fails: Fresh.app was written"
# A build with warnings makes the bundle, and keeps its exit status.
FAKE_EXIT=2 run --name=Warned; expect 2 "boink: Warned.app" warnings
[ -x Warned.app/Contents/MacOS/Warned ] || bad "warnings: no bundle"

# A directory that a stopped run left stays, and the next free number is taken.
mkdir .Warned.app.partial-0 && echo stale > .Warned.app.partial-0/file
run --name=Warned; expect 0 "boink: Warned.app" "a stale directory"
[ "$(cat .Warned.app.partial-0/file)" = stale ] || bad "a stale directory changed"
[ ! -e .Warned.app.partial-1 ] || bad "a stale directory: .partial-1 is left"
for n in 1 2 3 4 5 6 7 8 9; do mkdir .Warned.app.partial-$n; done
run --name=Warned; expect 2 "delete the directories .Warned.app.partial-0 to -9" "ten stale directories"
rm -rf .Warned.app.partial-?

# 4. What boink bundle did not make stays, and the build does not run.
mkdir -p Data.app/Contents && echo keep > Data.app/Contents/file
mkdir -p Hand.app/Contents && printf '<plist><dict/></plist>' > Hand.app/Contents/Info.plist
echo keep > File.app
ln -s 'Field & Notes.app' Link.app
for name in Data Hand File Link; do
	run --name=$name; expect 2 "$name.app exists and boink bundle did not make it" "existing $name.app"
	[ ! -s "$LOG" ] || bad "existing $name.app: roc ran"
done
[ "$(cat Data.app/Contents/file)$(cat File.app)" = keepkeep ] && [ -L Link.app ] && [ -f Hand.app/Contents/Info.plist ] || bad "an existing file changed"

# 5. No assets: no icon, no icon key, no tool but codesign. The default name is the directory's.
mkdir -p "$work/todo"
app "$url" > "$work/todo/app.roc"
run "$work/todo/app.roc"
expect 0 "boink: Todo.app (dev.boink.Todo, version 1.0, build 1; ad-hoc signature)" plain
same "./Contents
./Contents/Info.plist
./Contents/MacOS
./Contents/MacOS/Todo
./Contents/Resources" "$(tree Todo.app)" "plain: the files of the bundle"
same "False" "$(plist Todo.app '"CFBundleIconFile" in p or "CFBundleURLTypes" in p')" "plain: no icon and no URL type"
grep -q '^sips' "$LOG" && bad "plain: sips ran"

# 6. A GPU app: the libraries in Frameworks, signed first, with a real identity.
for f in libboink_gpu.dylib libwgpu_native.dylib THIRD_PARTY_LICENSES.md; do echo "$f" > "$work/gpu/$f"; done
id='Developer ID Application: A B (TEAM)'
FAKE_PROGRAM=boink:core.GpuDevice.open! GPU_DIR=$work/gpu run --name=Gpu --id=com.example.gpu --sign="$id"
expect 0 "$id)" gpu
same "./Contents/Frameworks
./Contents/Frameworks/libboink_gpu.dylib
./Contents/Frameworks/libwgpu_native.dylib
./Contents/MacOS/Gpu
./Contents/Resources/licenses/wgpu-native.md" "$(tree Gpu.app | grep 'Frameworks\|MacOS/\|wgpu-native\.md')" "gpu: the files of the libraries"
flags="codesign --force --options runtime --timestamp --sign $id .Gpu.app.partial-0/Gpu.app"
same "$flags/Contents/Frameworks/libboink_gpu.dylib
$flags/Contents/Frameworks/libwgpu_native.dylib
$flags" "$(grep '^codesign' "$LOG")" "gpu: the signatures"
FAKE_PROGRAM=boink:core.GpuDevice.open! GPU_DIR=$work/none run --name=NoGpu
expect 2 "boink build gave no libboink_gpu.dylib" "gpu without libraries"
[ ! -e NoGpu.app ] || bad "gpu without libraries: NoGpu.app was written"
no_partial gpu

# 6b. An app with files, sounds, saves or text: the library in Frameworks, signed first, and the
# assets of its plugins with its own in Resources.
pkg=$work/cache/roc/packages/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax/media
mkdir -p "$pkg/arm64mac" .boink/app/assets/icons
echo licenses > "$pkg/PACKS-LICENSES.md"
echo notices > "$pkg/../NOTICES.md"
echo made > .boink/app/assets/icons/two.svg
export XDG_CACHE_HOME=$work/cache
FAKE_PROGRAM=boink:core.Asset.open!.media run --name=NoMedia
expect 1 "libboink_media.dylib in the platform bundle" "media without the library"
[ ! -e NoMedia.app ] || bad "media without the library: NoMedia.app was written"
no_partial media
echo dylib > "$pkg/arm64mac/libboink_media.dylib"
FAKE_PROGRAM=boink:core.Asset.open!.media run --name=NoPacks
expect 1 "libboink_packs.dylib in the platform bundle" "media without the decoders of packs"
# The bytes that a `libboink_packs` of this boink has (hostlib/pack/formats.zig).
sed -n 's/^pub const mark = "\(.*\)";$/\1/p' "$here/../../../hostlib/pack/formats.zig" > "$pkg/arm64mac/libboink_packs.dylib"
FAKE_PROGRAM=boink:core.Asset.open!.media run --name=Media --id=com.example.media --sign="$id"
expect 0 "$id)" media
same "./Contents/Frameworks
./Contents/Frameworks/libboink_media.dylib
./Contents/Frameworks/libboink_packs.dylib
./Contents/MacOS/Media
./Contents/Resources/assets/icons/one.svg
./Contents/Resources/assets/icons/two.svg
./Contents/Resources/licenses/boink-packs.md
./Contents/Resources/licenses/boink.md" "$(tree Media.app | grep 'Frameworks\|MacOS/\|\.svg\|\.md')" "media: the files"
flags="codesign --force --options runtime --timestamp --sign $id .Media.app.partial-0/Media.app"
same "$flags/Contents/Frameworks/libboink_media.dylib
$flags/Contents/Frameworks/libboink_packs.dylib
$flags" "$(grep '^codesign' "$LOG")" "media: the signatures"
# The mixer with its licenses only for an app that opens it.
FAKE_PROGRAM=boink:core.Audio.open!.media run --name=NoMixer
expect 1 "libboink_audio.dylib in the platform bundle" "audio without the library"
[ ! -e NoMixer.app ] || bad "audio without the library: NoMixer.app was written"
echo dylib > "$pkg/arm64mac/libboink_audio.dylib"
echo licenses > "$pkg/AUDIO-LICENSES.md"
FAKE_PROGRAM=boink:core.Audio.open!.media run --name=Mixer --id=com.example.mixer --sign="$id"
expect 0 "$id)" audio
same "./Contents/Frameworks/libboink_audio.dylib
./Contents/Frameworks/libboink_media.dylib
./Contents/Resources/licenses/boink-audio.md
./Contents/Resources/licenses/boink.md" "$(tree Mixer.app | grep 'Frameworks/\|\.md')" "audio: the files"
flags="codesign --force --options runtime --timestamp --sign $id .Mixer.app.partial-0/Mixer.app"
same "$flags/Contents/Frameworks/libboink_media.dylib
$flags/Contents/Frameworks/libboink_audio.dylib
$flags" "$(grep '^codesign' "$LOG")" "audio: the signatures"
FAKE_PROGRAM=boink:core.Saves.libmedia run --name=Quiet
expect 0 "" "saves beside packs and a mixer"
same "./Contents/Frameworks/libboink_media.dylib
./Contents/Resources/licenses/boink.md" "$(tree Quiet.app | grep 'Frameworks/\|\.md')" "saves beside packs and a mixer: the files"
rm -r .boink
unset XDG_CACHE_HOME

# 7. Refused before the build.
refused() { # text args...
	local text=$1; shift
	run "$@"; expect 2 "$text" "$*"
	[ ! -s "$LOG" ] || bad "$*: roc ran"
}
app "https://x/roc-boink-blitz-3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst" > blitz.roc
refused "blitz.roc is not an app of the macOS platform" blitz.roc
refused "cannot read none.roc" none.roc
refused 'has a `/`' --name=a/b
refused 'starts with a `.`' --name=..
refused 'is empty' --name=
refused 'has a control character' --name=$'a\nb'
refused "--id=notes: a reverse DNS name" --id=notes
refused "--version=1.0b" --version=1.0b
refused "--build=x" --build=x
refused "--url-scheme=https:" --url-scheme=https
refused "--sign= names no identity" --sign=
refused "--name takes its value after" --name Notes
refused "--output=x is not an option" --output=x
refused "-o is not an option" -o x
refused "--headless is not an option" --headless
refused "a .app holds the program of --target=arm64mac" --target=x64glibc
refused "cannot read the icon none.png" --icon=none.png
refused "is not a PNG file" --icon=app.roc
# Off a Mac, without the tests' variable.
if [ "$(uname)" != Darwin ]; then
	: > "$LOG"
	got=$(timeout 60 "$boink" bundle --roc="$work/bin/roc" 2>&1); status=$?
	expect 2 "it runs on macOS only" "on linux"
	[ ! -s "$LOG" ] || bad "on linux: roc ran"
fi

# 8. A template app builds from its copy in .boink/.
mkdir -p "$work/tpl"
printf 'app [Model, main] {\n\tpf: platform "%s",\n}\n\nModel : {}\n\nmain = App.{ init!, view }\n' "$url" > "$work/tpl/app.roc"
printf '<script lang="roc">\nModel : {}\n</script>\n<vstack><text>x</text></vstack>\n' > "$work/tpl/Page.boink"
run --name=Tpl --target=macos "$work/tpl/app.roc"
expect 0 "boink: Tpl.app" templates
grep -q '^roc build .*/tpl/\.boink/app/app\.roc --output=' "$LOG" || bad "templates: roc's words: $(cat "$LOG")"
exit $fail
