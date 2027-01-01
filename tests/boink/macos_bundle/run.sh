#!/usr/bin/env bash
# `boink bundle` (zig/boink/src/macapp.zig) with stand-ins: a `roc` that writes a fake program
# to --output, and `sips`, `iconutil`, `codesign`, `ditto` and `xcrun` on PATH that log their words.
# BOINK_BUNDLE_TEST lets the command run off a Mac. What the real tools make of the bundle is
# checked on a Mac only (scripts/macos-release.sh bundle-cli). The cases of `macos` in Build.roc
# build the plugin runner with <roc>.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$1 work=$3
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$(dirname "$0")/../../.." && pwd)
export REAL_ROC=$(realpath "$2")
rm -rf "$work"
mkdir -p "$work/bin" "$work/proj/assets/icons" "$work/gpu"
work=$(cd "$work" && pwd)
export LOG=$work/log
unset BOINK_NOTARY_PROFILE BOINK_NOTARY_KEY BOINK_NOTARY_KEY_ID BOINK_NOTARY_ISSUER
fail=0
bad() { printf 'FAIL %s\n' "$*"; fail=1; }

# FAKE_EXIT: roc's exit. FAKE_PROGRAM: what the program holds; `none`: roc writes no program.
# A call that builds no app.roc (the plugin runner of a Build.roc) is the real roc's.
cat > "$work/bin/roc" <<'SH'
#!/bin/sh
app=; for a in "$@"; do case $a in app.roc|*/app.roc) app=1 ;; esac; done
[ "$app" ] || exec "$REAL_ROC" "$@"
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
# The entitlements file is gone with the .partial directory: keep a copy.
prev=; for a in "$@"; do [ "$prev" != --entitlements ] || cp "$a" "$LOG.entitlements"; prev=$a; done
exit "${FAKE_SIGN_EXIT:-0}"
SH
# ditto -c -k --keepParent APP ZIP: the zip says whether the app had its ticket.
cat > "$work/bin/ditto" <<'SH'
#!/bin/sh
echo "ditto $*" >> "$LOG"
{ echo zip; [ ! -e "$4/Contents/stapled" ] || echo stapled; } > "$5"
SH
# FAKE_NOTARY: the status that notarytool reports. FAKE_STAPLE_EXIT: stapler's exit.
cat > "$work/bin/xcrun" <<'SH'
#!/bin/sh
echo "xcrun $*" >> "$LOG"
case "$1 $2" in
"notarytool submit") printf '{"id":"abc-123","status":"%s","message":"Processing complete"}\n' "${FAKE_NOTARY:-Accepted}" ;;
"stapler staple") [ "${FAKE_STAPLE_EXIT:-0}" = 0 ] && touch "$3/Contents/stapled"; exit "${FAKE_STAPLE_EXIT:-0}" ;;
esac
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
	got=$(PATH=$work/bin:$PATH BOINK_BUNDLE_TEST=1 timeout "${RUN_TIMEOUT:-60}" "$boink" bundle --roc="$work/bin/roc" "$@" 2>&1)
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
want="{'CFBundleExecutable': 'Field & Notes', 'CFBundleIdentifier': 'dev.boink.Field---Notes', 'CFBundleName': 'Field & Notes', 'CFBundleIconFile': 'AppIcon', 'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': '2.1.0', 'CFBundleVersion': '42', 'LSMinimumSystemVersion': '15.0', 'CFBundleDevelopmentRegion': 'en', 'NSHighResolutionCapable': True, 'BoinkBundle': True, 'CFBundleURLTypes': [{'CFBundleURLName': 'dev.boink.Field---Notes', 'CFBundleURLSchemes': ['notes']}]}"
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

# Notarize: the tools in their order, and no credential in the output.
notary_log() { grep '^ditto\|^xcrun' "$LOG"; }
export BOINK_NOTARY_KEY=$work/SECRET.p8 BOINK_NOTARY_KEY_ID=SECRETID BOINK_NOTARY_ISSUER=SECRET-ISSUER
run --name=Sent --sign="$id" --notarize
expect 0 "boink: Sent.zip (notarized)" notarize
case $got in *SECRET*) bad "notarize: a credential is shown: $got" ;; esac
zip=.Sent.app.partial-0/Sent.zip
same "ditto -c -k --keepParent Sent.app $zip
xcrun notarytool submit $zip --wait --output-format json --key $BOINK_NOTARY_KEY --key-id SECRETID --issuer SECRET-ISSUER
xcrun stapler staple Sent.app
xcrun stapler validate Sent.app
ditto -c -k --keepParent Sent.app $zip" "$(notary_log)" "notarize: the tools"
same "zip
stapled" "$(cat Sent.zip)" "notarize: the zip to publish"
grep -q -- --notarize "$LOG" && bad "notarize: roc got --notarize"
no_partial notarize
FAKE_NOTARY=Invalid run --name=Turned --sign="$id" --notarize
expect 2 "xcrun notarytool log abc-123" rejected
case $got in *SECRET*) bad "rejected: a credential is shown: $got" ;; esac
[ -x Turned.app/Contents/MacOS/Turned ] || bad "rejected: the signed app is gone"
[ ! -e Turned.zip ] && ! grep -q stapler "$LOG" || bad "rejected: a zip or a staple"
FAKE_STAPLE_EXIT=65 run --name=Turned --sign="$id" --notarize
expect 2 "stapler failed" "stapler fails"
[ ! -e Turned.zip ] || bad "stapler fails: a zip"
no_partial rejected
unset BOINK_NOTARY_KEY_ID
refused "BOINK_NOTARY_PROFILE, or all of" --sign="$id" --notarize
BOINK_NOTARY_PROFILE=work run --name=Sent --sign="$id" --notarize
expect 0 "Sent.zip (notarized)" "a keychain profile"
grep -q '^xcrun notarytool submit .* --output-format json --keychain-profile work$' "$LOG" || bad "a keychain profile: $(notary_log)"
refused "--notarize needs --sign=IDENTITY" --notarize
refused "--notarize takes no value" --sign="$id" --notarize=1
unset BOINK_NOTARY_KEY BOINK_NOTARY_ISSUER
refused "--notarize needs the variable" --sign="$id" --notarize

# 8. A template app builds from its copy in .boink/.
mkdir -p "$work/tpl"
printf 'app [Model, main] {\n\tpf: platform "%s",\n}\n\nModel : {}\n\nmain = App.{ init!, view }\n' "$url" > "$work/tpl/app.roc"
printf '<script lang="roc">\nModel : {}\n</script>\n<vstack><text>x</text></vstack>\n' > "$work/tpl/Page.boink"
run --name=Tpl --target=macos "$work/tpl/app.roc"
expect 0 "boink: Tpl.app" templates
grep -q '^roc build .*/tpl/\.boink/app/app\.roc --output=' "$LOG" || bad "templates: roc's words: $(cat "$LOG")"

# 9. The `macos` of Build.roc, with the real roc for its runner.
mkdir -p "$work/mac"
cd "$work/mac" || exit 1
app "$url" > app.roc
pf=$(realpath --relative-to="$work/mac" "$repo/platforms/plugin/main.roc")
api=$(realpath --relative-to="$work/mac" "$repo/packages/plugin/main.roc")
# build_roc CALLS: a Build.roc whose `macos` is `MacBundle.none` and the CALLS.
build_roc() {
	cat > Build.roc <<ROC
app [build] {
	pf: platform "$pf",
	plugin: "$api",
}

import plugin.Build
import plugin.MacBundle

build : Build
build = Build.{
	macos: MacBundle.none
		$1,
}
ROC
}
export RUN_TIMEOUT=580

build_roc '.name("Notes & Co")
		.id("com.example.notes")
		.version("1.2.0", "7")
		.copyright("(c) 2026 <J>")
		.category("public.app-category.productivity")
		.minimum_macos("15.2")
		.language("de")
		.url_scheme("notes")
		.document_types([{ name: "Plain text", types: ["public.plain-text"], extensions: ["txt"], role: Editor, rank: Alternate }])
		.plain_http(["printer.local"])
		.dock_icon(Bool.False)'
run
expect 0 "boink: Notes & Co.app (com.example.notes, version 1.2.0, build 7; ad-hoc signature)" "Build.roc"
[ -x "Notes & Co.app/Contents/MacOS/Notes & Co" ] || bad "Build.roc: the program has not the name of Build.roc"
[ "$(tree 'Notes & Co.app' | grep -c MacOS/)" = 1 ] || bad "Build.roc: more than the program in MacOS"
want="{'CFBundleExecutable': 'Notes & Co', 'CFBundleIdentifier': 'com.example.notes', 'CFBundleName': 'Notes & Co', 'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': '1.2.0', 'CFBundleVersion': '7', 'LSMinimumSystemVersion': '15.2', 'CFBundleDevelopmentRegion': 'de', 'CFBundleDisplayName': 'Notes & Co', 'NSHumanReadableCopyright': '(c) 2026 <J>', 'LSApplicationCategoryType': 'public.app-category.productivity', 'NSHighResolutionCapable': True, 'BoinkBundle': True, 'CFBundleURLTypes': [{'CFBundleURLName': 'com.example.notes', 'CFBundleURLSchemes': ['notes']}], 'LSUIElement': True, 'CFBundleDocumentTypes': [{'CFBundleTypeName': 'Plain text', 'LSItemContentTypes': ['public.plain-text'], 'CFBundleTypeRole': 'Editor', 'LSHandlerRank': 'Alternate'}, {'CFBundleTypeName': 'Plain text', 'CFBundleTypeExtensions': ['txt'], 'CFBundleTypeRole': 'Editor', 'LSHandlerRank': 'Alternate'}], 'NSAppTransportSecurity': {'NSExceptionDomains': {'printer.local': {'NSExceptionAllowsInsecureHTTPLoads': True}}}}"
same "$want" "$(plist 'Notes & Co.app' p)" "Build.roc: Info.plist"
no_partial "Build.roc"

# The flags win, and the lists stay.
run --name=Flags --id=com.example.flags --version=3 --build=4 --url-scheme=flags
expect 0 "boink: Flags.app (com.example.flags, version 3, build 4;" "the flags win"
[ -x Flags.app/Contents/MacOS/Flags ] || bad "the flags win: the program"
same "Flags com.example.flags 3 4 ['flags'] True" "$(plist Flags.app '" ".join(str(x) for x in (p["CFBundleName"], p["CFBundleIdentifier"], p["CFBundleShortVersionString"], p["CFBundleVersion"], p["CFBundleURLTypes"][0]["CFBundleURLSchemes"], p["LSUIElement"]))')" "the flags win: Info.plist"

# What boink bundle did not make stays, also when Build.roc names it.
mv "Notes & Co.app" made.app && mkdir -p "Notes & Co.app" && echo keep > "Notes & Co.app/file"
run
expect 2 "Notes & Co.app exists and boink bundle did not make it" "an existing Build.roc name"
[ "$(cat 'Notes & Co.app/file')" = keep ] || bad "an existing Build.roc name changed"
no_partial "an existing Build.roc name"
rm -rf "Notes & Co.app" made.app

# The App Sandbox: the entitlements file, the signature and the key that the host checks.
build_roc '.sandbox([Network, PickedFiles])'
run --name=Boxed
expect 0 "boink: Boxed.app" sandbox
same "codesign --force --sign - --entitlements .Boxed.app.partial-0/entitlements.plist .Boxed.app.partial-0/Boxed.app" "$(grep '^codesign' "$LOG")" "sandbox: the signature"
same "{'com.apple.security.app-sandbox': True, 'com.apple.security.network.client': True, 'com.apple.security.files.user-selected.read-write': True}" "$(python3 -I -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb")))' "$LOG.entitlements")" "sandbox: the entitlements file"
same True "$(plist Boxed.app 'p["BoinkSandbox"]')" "sandbox: Info.plist"
[ -z "$(tree Boxed.app | grep entitlements)" ] || bad "sandbox: the entitlements file is in the bundle"
build_roc '.sandbox([])'
rm "$LOG.entitlements"
run --name=Boxed --sign="$id"
expect 0 "boink: Boxed.app" "an empty sandbox"
grep -q -- '--options runtime --timestamp --sign .* --entitlements ' "$LOG" || bad "an empty sandbox: the signature: $(cat "$LOG")"
same "{'com.apple.security.app-sandbox': True}" "$(python3 -I -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb")))' "$LOG.entitlements")" "an empty sandbox: the entitlements file"
build_roc '.name("Open")'
run
same False "$(plist Open.app '"BoinkSandbox" in p')" "no sandbox: Info.plist"
grep -q -- --entitlements "$LOG" && bad "no sandbox: entitlements"

# A value that cannot be used stops the build, at its line.
build_roc '.name("Notes")
		.id("notes")'
run
expect 1 "MACOS BUNDLE" "a bad id"
expect 1 "The identifier \`notes\` is not a reverse DNS name" "a bad id"
expect 1 "Build.roc:13:" "a bad id"
[ ! -e Notes.app ] || bad "a bad id: Notes.app was written"

# Grants (grants.zig): the marks of the program against `sandbox`. An app without grants (the
# cases above) is not checked. FAKE_PROGRAM holds the marks. A service without its grant fails
# the `boink build` that the bundle runs.
sealed=boink:core.Grant.sealed.mark
build_roc '.name("Granted")
		.sandbox([Network, Camera])'
FAKE_PROGRAM="boink:core.Grant.http.mark" run
expect 0 "warning: no grant of the app needs Camera of \`sandbox\`" "an entitlement that no grant needs"
case $got in *"needs Network"*) bad "a needed entitlement is warned: $got" ;; esac
rm -rf Granted.app
FAKE_PROGRAM="boink:core.Grant.microphone.mark" run
expect 2 "a grant of the app needs Microphone: add it to \`sandbox\`" "a missing entitlement"
[ ! -e Granted.app ] || bad "a missing entitlement: Granted.app was written"
FAKE_PROGRAM="boink:core.Grant.processes.mark" run
expect 2 "which a sandboxed app cannot have" "processes in the sandbox"
[ ! -e Granted.app ] || bad "processes in the sandbox: Granted.app was written"
# The usage texts, which a capture grant needs, with or without a sandbox.
build_roc '.name("Granted")'
FAKE_PROGRAM="boink:core.Grant.camera.mark" run
expect 2 "a grant of the app needs a usage text: set \`camera_usage\`" "a missing usage text"
[ ! -e Granted.app ] || bad "a missing usage text: Granted.app was written"
FAKE_PROGRAM="boink:core.Media" run
expect 0 "warning: the app uses Media" "Media without grants"
rm -rf Granted.app
build_roc '.name("Granted")
		.microphone_usage("Records memos.")
		.camera_usage("Takes photos.")'
FAKE_PROGRAM="boink:core.Grant.microphone.mark boink:core.Grant.camera.mark" run
expect 0 "boink: Granted.app" "usage texts"
same "Records memos.|Takes photos." "$(plist Granted.app '"|".join([p["NSMicrophoneUsageDescription"], p["NSCameraUsageDescription"]])')" "usage texts: Info.plist"
# Without a sandbox: an ad-hoc signature has no hardened runtime and no entitlements; a real
# identity has both, for the capture grants only.
grep -q -- --entitlements "$LOG" && bad "hardened runtime: entitlements in an ad-hoc signature"
rm -rf Granted.app
FAKE_PROGRAM="boink:core.Grant.microphone.mark boink:core.Grant.camera.mark boink:core.Grant.http.mark boink:core.Grant.processes.mark" run --sign="$id"
expect 0 "boink: Granted.app" "hardened runtime"
same "codesign --force --options runtime --timestamp --sign $id --entitlements .Mac.app.partial-0/entitlements.plist .Mac.app.partial-0/Granted.app" "$(grep '^codesign' "$LOG")" "hardened runtime: the signature"
same "{'com.apple.security.device.camera': True, 'com.apple.security.device.audio-input': True}" "$(python3 -I -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb")))' "$LOG.entitlements")" "hardened runtime: the entitlements file"
rm -rf Granted.app
FAKE_PROGRAM="boink:core.Grant.http.mark" run --sign="$id"
expect 0 "boink: Granted.app" "hardened runtime, no capture grant"
grep -q -- --entitlements "$LOG" && bad "hardened runtime, no capture grant: entitlements"
rm -rf Granted.app
build_roc '.name("Granted")'
FAKE_PROGRAM="$sealed boink:core.Sqlite.open.mark" run
expect 1 "the app uses Sqlite, but its grants have no Grant.sqlite" "a service without its grant"
[ ! -e Granted.app ] || bad "a service without its grant: Granted.app was written"
# Without grants: `Media` and a usage text give the entitlement of the device.
build_roc '.name("Memo").microphone_usage("Records memos.")'
FAKE_PROGRAM="boink:core.Media" run --sign="$id"
expect 0 "boink: Memo.app" "Media without grants, hardened runtime"
same "{'com.apple.security.device.audio-input': True}" "$(python3 -I -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb")))' "$LOG.entitlements")" "Media without grants, hardened runtime: the entitlements file"
rm -rf Memo.app
build_roc '.name("Memo").microphone_usage("Records memos.").sandbox([Network])'
FAKE_PROGRAM="boink:core.Media" run
expect 2 "has a usage text, so it needs Microphone: add it to \`sandbox\`" "Media without grants, sandbox"
[ ! -e Memo.app ] || bad "Media without grants, sandbox: Memo.app was written"
build_roc '.name("Memo").microphone_usage("Records memos.").sandbox([Network, Microphone])'
FAKE_PROGRAM="boink:core.Media" run
expect 0 "boink: Memo.app" "Media without grants, sandbox with Microphone"
case $got in *"warning:"*) bad "an app without grants has a warning: $got" ;; esac
rm -rf Memo.app
no_partial grants

# A template app: the copy of its templates in .boink/ keeps the data of Build.roc.
printf '<script lang="roc">\nModel : {}\n</script>\n<text>hi</text>\n' > Note.boink
build_roc '.name("Templates").microphone_usage("Records memos.")'
run
expect 0 "boink: Templates.app" "Build.roc with a template"
same "Records memos." "$(plist Templates.app 'p.get("NSMicrophoneUsageDescription")')" "Build.roc with a template: Info.plist"
rm -rf Templates.app Note.boink

# The values of an earlier build do not stay.
rm Build.roc
run
expect 0 "boink: Mac.app (dev.boink.Mac, version 1.0, build 1;" "Build.roc is gone"
unset RUN_TIMEOUT
exit $fail
