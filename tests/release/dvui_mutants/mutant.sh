#!/usr/bin/env bash
# The revert-check mutants of REL3 R2 (the DVUI platform bundle, scripts/release-dvui.sh).
# Without DVUI_MAC_TARGETS (the Mac job's dvui-arm64mac/) the bundles have no arm64mac (DVUI_NO_MAC).
# mutant.sh NAME DIST: copy the release DIST (scripts/release.sh's, without the DVUI rows), run
# scripts/release-dvui.sh VERSION on the copy and then its `check`, with mutant NAME applied to
# a copy of the scripts (a tree of links to this checkout with its own scripts/release-dvui.sh;
# the checkout is not edited) or to a copy of boink's sources (`zig build --build-file
# zig/boink/build.zig -Dsrc=<copy>`). Each command is time-limited. Prints "MUTANT NAME:
# killed|SURVIVED|pass|FAILED ..." and "WITNESS NAME HASH", the platform bundle's hash.
#
# | Mutant           | Edit                                                    | Caught by                         |
# |------------------|---------------------------------------------------------|-----------------------------------|
# | none             | none                                                    | the bundle and its check pass     |
# | no-headless-host | the headless libhost.a is not in the stage              | the stage's target files check    |
# | no-target-file   | libSDL3.a of x64mingw is not in the stage               | the stage's target files check    |
# | no-target-license| no license text for the x64mingw target (mingw-w64)     | dvui_license_check                |
# | no-headless-roc  | the same, and that check is off                         | roc bundle (or nothing: a finding)|
# | no-licenses      | no license files in the platform's stage                | dvui_license_check                |
# | no-ak-crate      | one crate of libaccesskit.a is dropped from the list    | dvui_license_check (--verify)     |
# | core-by-path     | the platform names core by a path                       | dvui_one_core                     |
# | headless-ignored | boink: `--headless` gives no replacement                | the check: SDL in the headless    |
# |                  |                                                         | build, its size                   |
# | no-gpu-lib       | wgpu-native of x64glibc is not in the stage             | the stage's target files check    |
# | gpu-not-picked   | boink: no second build on gpu.roc                       | the check: the GPU app            |
# | no-target-notice | no wgpu-native.md in arm64glibc's build (a zig-out copy)| package-dvui.sh, the GPU platform |
# | unit-*           | dvuigpu.zig (no release)                                | `zig test` of dvuigpu.zig         |
set -u
cd "$(dirname "$0")/../../.."
root=$PWD
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
name=$1
[ -n "${DVUI_MAC_TARGETS:-}" ] || export DVUI_NO_MAC=1
dist=$(cd "$2" && pwd) || exit 2
version=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$dist/manifest.json") || exit 2
out=$root/.tmp/dvui-mutant/$name
rm -rf "$out"
mkdir -p "$out/tree/scripts"
# The tree: a link to each entry of the checkout, and scripts/ with a copy of release-dvui.sh.
# .roc-version: release-dvui.sh writes its nightly into header-dvui.roc.
for f in "$root"/* "$root"/.git "$root"/.roc-version; do
	[ "$(basename "$f")" = scripts ] || ln -s "$f" "$out/tree/$(basename "$f")"
done
mkdir -p "$out/tree/.tmp"
ln -s "$root/.tmp/tmp" "$out/tree/.tmp/tmp"
for f in "$root"/scripts/*; do ln -s "$f" "$out/tree/scripts/$(basename "$f")"; done
rm "$out/tree/scripts/release-dvui.sh"
cp scripts/release-dvui.sh "$out/tree/scripts/release-dvui.sh"
edit() { # file old new
	python3 -I - "$@" <<-'PY' || exit 3
		import sys
		p, old, new = sys.argv[1:]
		s = open(p).read()
		if s.count(old) != 1:
		    sys.exit("mutant: %s: %d matches of %r" % (p, s.count(old), old))
		open(p, "w").write(s.replace(old, new))
	PY
}
rd=$out/tree/scripts/release-dvui.sh
headless='	scripts/package-dvui.sh platform "$st/headless" headless "$core_url" $targets || die "release_dvui: the headless platform'"'"'s stage"'
boink=$root/zig-out/bin/boink
# A copy of boink's sources in $out/src, and boink built from it.
boink_src() { cp -r zig/boink/src "$out/src"; }
boink_built() {
	timeout 300 tools/zig/zig build --build-file zig/boink/build.zig -Dsrc="$out/src" --prefix "$out/boink" > "$out/zig.log" 2>&1 || { cat "$out/zig.log"; echo "MUTANT $name: boink did not build"; exit 9; }
	boink=$out/boink/bin/boink
}
# unit_test: dvuigpu.zig of the copy fails its tests; ends the run.
unit_test() {
	if timeout 300 tools/zig/zig test "$out/src/dvuigpu.zig" > "$out/zig.log" 2>&1; then echo "MUTANT $name: SURVIVED"; else
		grep -q 'failed' "$out/zig.log" && echo "MUTANT $name: killed (zig test)" || { tail -20 "$out/zig.log"; echo "MUTANT $name: FAILED (did not compile)"; }
	fi
	exit 0
}
case $name in
none) ;;
no-headless-host) edit "$rd" "$headless" "$headless
	rm \"\$st/headless/targets/x64glibc/libhost.a\"" ;;
no-headless-roc) edit "$rd" "$headless" "$headless
	rm \"\$st/headless/targets/x64glibc/libhost.a\""
	edit "$rd" '	dvui_target_files "$st" $targets || die' '	true || die' ;;
no-target-file) edit "$rd" "$headless" "$headless
	rm \"\$st/targets/x64mingw/libSDL3.a\"" ;;
no-target-license) edit "$rd" '	dvui_license_check "$st" $targets || die' '	rm "$st/licenses/boink/mingw-w64-COPYING"
	dvui_license_check "$st" $targets || die' ;;
no-licenses) edit "$rd" '	scripts/package-dvui.sh license-files "$st" || die "release_dvui: the license files"' '' ;;
no-ak-crate) edit "$rd" '	dvui_license_check "$st" $targets || die' '	sed -i "/^| zbus /d" "$st/THIRD_PARTY_LICENSES.md"
	dvui_license_check "$st" $targets || die' ;;
core-by-path) edit "$rd" 'scripts/package-dvui.sh platform "$st" window "$core_url"' 'scripts/package-dvui.sh platform "$st" window ../../packages/core/main.roc' ;;
no-gpu-lib) edit "$rd" '	dvui_target_files "$st" $targets || die' '	rm "$st/gpu/x64glibc/libwgpu_native.so"
	dvui_target_files "$st" $targets || die' ;;
no-target-notice)
	rm "$out/tree/zig-out"
	mkdir "$out/tree/zig-out"
	cp -r zig-out/dvui-release "$out/tree/zig-out/dvui-release"
	rm "$out/tree/zig-out/dvui-release/aarch64-linux/window-gpu/wgpu-native.md" || exit 3 ;;
gpu-not-picked)
	boink_src
	edit "$out/src/dvuigpu.zig" 'if (uses != (on != null)) {' 'if (false) {'
	boink_built ;;
unit-no-second-run)
	boink_src
	edit "$out/src/dvuigpu.zig" 'if (uses != (on != null)) {' 'if (false) {'
	unit_test ;;
unit-marker-stays)
	boink_src
	edit "$out/src/dvuigpu.zig" 'cwd.deleteFile(io, marker) catch {};' ''
	unit_test ;;
unit-no-lib)
	boink_src
	edit "$out/src/dvuigpu.zig" 'for (sources, [_][]const u8{ name, notices }) |s, n| {' 'for (sources[1..], [_][]const u8{notices}) |s, n| {'
	unit_test ;;
unit-any-url)
	boink_src
	edit "$out/src/dvuigpu.zig" 'if (stage.urlPlatform(spec) != .dvui) return null;' ''
	unit_test ;;
unit-errors-go-on)
	boink_src
	edit "$out/src/dvuigpu.zig" '    if (code != 0 and code != 2) return .{ .code = code };
    const exe' '    const exe'
	unit_test ;;
headless-ignored)
	boink_src
	edit "$out/src/main.zig" '        if (std.mem.eql(u8, x, "--headless")) {
            headless = true;' '        if (std.mem.eql(u8, x, "--headless")) {'
	edit "$out/src/main.zig" '    var headless = false;' '    const headless = false;'
	boink_built
	;;
*) echo "mutant: no mutant $name"; exit 2 ;;
esac
cp -r "$dist" "$out/dist"
(cd "$out/tree" && ROC=$root/tools/roc/roc timeout 300 scripts/release-dvui.sh "$version" "$out/dist") > "$out/release.log" 2>&1
rc=$?
check=skipped
if [ $rc -eq 0 ]; then
	(cd "$out/tree" && BOINK=$boink ROC=$root/tools/roc/roc timeout 280 scripts/release-dvui.sh check "$out/dist") > "$out/check.log" 2>&1
	rc=$?
	check=$rc
fi
pf=$(sed -n 's/^roc-boink-dvui-platform .*-\([^-]*\)\.tar\.zst$/\1/p' "$out/dist/urls.txt" 2>/dev/null)
echo "WITNESS $name ${pf:-none}"
case $name in
none)
	if [ $rc -eq 0 ]; then echo "MUTANT none: pass"; else tail -30 "$out/release.log" "$out/check.log" 2>/dev/null; echo "MUTANT none: FAILED (rc $rc)"; fi ;;
*)
	if [ $rc -ne 0 ]; then
		why=$(grep -hE 'release-dvui: |package-dvui: |FAIL|missing target file|error' "$out/release.log" "$out/check.log" 2>/dev/null | head -3 | tr '\n' ' ')
		echo "MUTANT $name: killed (rc $rc, check $check): $why"
	else
		echo "MUTANT $name: SURVIVED"
	fi ;;
esac
