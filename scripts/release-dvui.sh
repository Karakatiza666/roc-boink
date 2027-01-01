#!/usr/bin/env bash
# The DVUI desktop platform and its vocabulary package as release bundles (REL3 R2):
#
# | Bundle                  | Kind     | From              | Holds                                            |
# |-------------------------|----------|-------------------|--------------------------------------------------|
# | roc-boink-dvui          | package  | packages/dvui     | the .roc modules (Dvui, Prop, Style, ...), the license files |
# | roc-boink-dvui-platform | platform | platforms/dvui    | the window platform at the root: main.roc (core by its release URL), the modules and one targets/ directory each for x64glibc (libhost.a, libSDL3.a, libaccesskit.a, libunwind.a, the C runtime files), arm64glibc (the same without AccessKit: no screen readers), x64mingw (the window host, SDL3, AccessKit, the MinGW runtime and import libraries) and arm64mac (made on a Mac: libhost.a, libSDL3.a, libaccesskit.a, .tbd stubs); headless/: the headless platform as a whole directory (its main.roc, the modules, the four targets/ with the headless host, no SDL); gpu.roc: the window platform with the GPU host (targets/T/libhost-gpu.a) for an app that uses core GpuDevice, and gpu/T/ (wgpu-native) with gpu/wgpu-native.md; media/T/: the libraries of files, saves, packs, sounds and SQLite (`zig build media-libs`), with their licenses in media/; LICENSE, THIRD_PARTY_NOTICES.md, THIRD_PARTY_LICENSES.md, licenses/ |
#
# An app names one URL: `pf: platform "<roc-boink-dvui-platform URL>"`, with core and
# `dvui: "<roc-boink-dvui URL>"`. `roc build app.roc` makes the window app. `boink build
# --headless app.roc` makes the headless one (a command-line tool: no window, no SDL): boink
# passes `--replace-dep <URL> <roc cache>/<hash>/headless/main.roc` (zig/boink/src/stage.zig).
#
# As a script (from any directory; needs the hosts, `scripts/release-dvui.sh build`):
#   scripts/release-dvui.sh steps
#       the host builds, one command a line (each one capped job: scripts/job.sh heavy).
#   scripts/release-dvui.sh build
#       run each line of `steps` as its own job (scripts/job.sh heavy --peak).
#   scripts/release-dvui.sh VERSION [RELEASE_DIR] [--no-mac]
#       DVUI_MAC_TARGETS=DIR: the dvui-arm64mac/ of the Mac job (`mac-targets`, built from this
#       commit). Without it the run fails; --no-mac (or DVUI_NO_MAC=1) leaves arm64mac out, for a
#       release without the Mac half or a test run.
#       after scripts/release.sh VERSION (RELEASE_DIR, default dist/VERSION: its manifest.json
#       and urls.txt give the base URL and core's URL): stage, check and bundle the two, add
#       their rows to manifest.json (kind "package" and "platform") and urls.txt (old rows of
#       the two names are replaced), write header-dvui.roc, and make SHA256SUMS again.
#   scripts/release-dvui.sh check RELEASE_DIR
#       the release as an x86_64 Linux user sees it: check_platform (scripts/release-lib.sh: a
#       fresh HOME and Roc cache filled from a local server of RELEASE_DIR, each bundle by its
#       kind) builds counter under header-dvui.roc; then in that home, apps on the URL: the
#       window builds with plain roc (counter --smoke, stdio --boink-run), the headless builds
#       with `--replace-dep URL <cache>/<hash>/headless/main.roc` (counter --smoke, lines
#       --boink-run; no SDL in them, a fourth of the window build at most), and with BOINK set,
#       counter with `boink build --headless` (the same executable as the build by hand), a
#       .boink app (examples/dvui/counter) built with boink and run on its script, and a counter
#       that uses core GpuDevice built with boink for each target (gpu.roc picked, wgpu-native
#       beside it) and started with no display. Prints
#       the sizes (download, expanded, each executable). Counter also links for arm64glibc,
#       x64mingw and arm64mac (the targets the platform has; nothing here can run them).
#   scripts/release-dvui.sh mac-targets OUT_DIR
#       (on an Apple silicon Mac; the release-bundle section of the Mac job) the arm64mac half of the
#       platform bundle, which Linux cannot make (SDL3 needs the SDK frameworks): zig builds both hosts
#       for macOS 15, and OUT_DIR gets window/ (libhost.a, libSDL3.a, libaccesskit.a and the
#       .tbd stubs, scripts/macos-stub-gen.py) and headless/ (libhost.a and its stubs, none
#       when it needs libSystem only), gpu/ (wgpu-native and wgpu-native.md), window.inputs and headless.inputs (the link line of the
#       arm64mac target, one name a line), stubs-*.txt and build.txt. package-dvui.sh reads it
#       as DVUI_MAC_TARGETS.
#   scripts/release-dvui.sh mac-check DIR
#       (Mac) apps built for arm64mac on the platforms made of DIR: counter, stdio and search,
#       headless and window. Each executable is checked (arm64 Mach-O, codesign -v, otool -L in
#       /usr/lib and /System/Library only, no SDK path), then run: counter --smoke, stdio --run,
#       search --boink-test, and the window counter in a window of the session (a click, a
#       screenshot, the exit check). Not SDL's offscreen driver: DVUI's AccessKit needs the
#       Cocoa window. DVUI_MAC_LINK_ONLY=1: the headless links only (any machine).
#
# The checks of a stage before `roc bundle`: one core (no header of the bundles names a
# package by a path; each main.roc names core by its release URL), each main.roc's target
# files are in the stage (roc bundle checks the root's only) and it lists exactly the release
# targets, and the license files (dvui_license_check: every file of targets/ is covered by a
# section and a text of its target).
#
# As a function: source scripts/release-lib.sh and this file, then `release_dvui VERSION DIR`.
# DIR is the release directory (scripts/release.sh's: its manifest.json and urls.txt name
# core); the bundles and their rows go there. It uses the caller's `stage` (a work
# directory), `home` (roc's home), `roc`, `die`, and, when core is not in the Roc cache of
# `home` yet, the local server of DIR (`serve_dir`, `serve_port`). Every name this file
# defines starts with `release_dvui` or `dvui_`.

# release_dvui VERSION DIR: stage, check and bundle roc-boink-dvui and roc-boink-dvui-platform
# into DIR, with their rows, header-dvui.roc and SHA256SUMS.
release_dvui() {
	local version=$1 new base core_url core_file pkg pf st
	new=$(cd "$2" && pwd) || die "release_dvui: no release directory $2"
	base=$(python3 -I -c '
import json, sys
m = json.load(open(sys.argv[1]))
if m.get("version") != sys.argv[2]:
    sys.exit("%s is the release %r, not %r" % (sys.argv[1], m.get("version"), sys.argv[2]))
print(m["base_url"].rstrip("/"))
' "$new/manifest.json" "$version") || die "release_dvui: no manifest of $version in $new (scripts/release.sh $version)"
	core_url=$(url_of roc-boink-core "$new") || die "release_dvui: $new/urls.txt has no roc-boink-core"
	core_file=${core_url##*/}
	local targets
	targets=$(dvui_targets)
	case " $targets " in
	*" arm64mac "*) dvui_mac_given "$new/manifest.json" ;;
	*)
		if [ -n "${dvui_test_targets:-}" ]; then
			echo "[release-dvui] WARNING: only the targets $targets (dvui_test_targets): a test bundle, not a release" >&2
		else
			echo "[release-dvui] no arm64mac (--no-mac or DVUI_NO_MAC=1): the platform has the targets $targets" >&2
		fi
		;;
	esac
	# roc bundle resolves the platform's packages: core into the Roc cache of $home, from the
	# local server of the release (by its hash, so the release URL need not be live).
	if [ ! -d "$home/.cache/roc/packages/$(dvui_hash "$core_file")" ]; then
		[ -n "${serve_port:-}" ] || die "release_dvui: core is not in the Roc cache of $home and no local server of $new runs (serve_dir)"
		fetch "$home" "$stage" "$core_file" package || die "release_dvui: cannot fetch $core_file from the local server"
	fi

	# The package: packages/dvui (the vocabulary), core by its URL.
	st=$stage/roc-boink-dvui
	rm -rf "$st"
	mkdir -p "$st"
	cp packages/dvui/*.roc "$st/"
	notices "$st"
	replace "$st/main.roc" 'core: "../core/main.roc"' "core: \"$core_url\""
	dvui_one_core "$st" "$core_url" || die "release_dvui: the stage of roc-boink-dvui has a second core"
	pkg=$(bundle roc-boink-dvui)

	# The platform: the window platform at the root, the headless one in headless/.
	st=$stage/roc-boink-dvui-platform
	rm -rf "$st"
	mkdir -p "$st"
	# shellcheck disable=SC2086
	scripts/package-dvui.sh platform "$st" window "$core_url" $targets || die "release_dvui: the window platform's stage"
	# shellcheck disable=SC2086
	scripts/package-dvui.sh platform "$st/headless" headless "$core_url" $targets || die "release_dvui: the headless platform's stage"
	# shellcheck disable=SC2086
	scripts/package-dvui.sh platform "$st" gpu "$core_url" $targets || die "release_dvui: the GPU platform's stage"
	# shellcheck disable=SC2086
	media_libs "$st" $targets
	# shellcheck disable=SC2086
	sqlite_libs "$st" $targets
	scripts/package-dvui.sh license-files "$st" || die "release_dvui: the license files"
	dvui_one_core "$st" "$core_url" || die "release_dvui: the stage of roc-boink-dvui-platform has a second core"
	# shellcheck disable=SC2086
	dvui_target_files "$st" $targets || die "release_dvui: a target file of the stage is missing"
	# shellcheck disable=SC2086
	dvui_license_check "$st" $targets || die "release_dvui: the license files of the stage"
	stage_template dvui "$st"
	pf=$(bundle roc-boink-dvui-platform)
	dvui_target_sizes "$st"
	echo "[release-dvui] $pkg: $(stat -c %s "$new/$pkg") B; $pf: $(stat -c %s "$new/$pf") B, $(du -sb --apparent-size "$st" | cut -f1) B expanded ($(du -sb --apparent-size "$st/headless" | cut -f1) B of it headless/)" >&2

	dvui_rows "$new" roc-boink-dvui "$pkg" roc-boink-dvui-platform "$pf"
	cat > "$new/header-dvui.roc" <<-ROC
		# An app on the DVUI platform of Boink $version: \`main = App.{ init!, view }\`. \`roc build\`
		# makes the window app; \`boink build --headless\` the headless one (a command-line tool).
		# msgpack: "$(msgpack_url)"
		app [Model, main] {
		${DVUI_TAB}pf: platform "$base/$pf",
		${DVUI_TAB}core: "$core_url",
		${DVUI_TAB}dvui: "$base/$pkg",
		${DVUI_TAB}roc: "$(tr -d ' \n' < .roc-version)",
		}
	ROC
	header_msgpack "$new/header-dvui.roc" || die "release_dvui: header-dvui.roc"
	! grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$new/header-dvui.roc" >&2 || die "release_dvui: header-dvui.roc has a path dependency"
	(cd "$new" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum > SHA256SUMS)
}
DVUI_TAB=$'\t'

# dvui_targets: the targets of the platform bundle (arm64mac not with DVUI_NO_MAC=1). A caller that
# makes a test bundle can set the shell variable dvui_test_targets to fewer.
dvui_targets() {
	if [ -n "${dvui_test_targets:-}" ]; then echo "$dvui_test_targets"; elif [ "${DVUI_NO_MAC:-}" = 1 ]; then echo "x64glibc arm64glibc x64mingw"; else echo "x64glibc arm64glibc x64mingw arm64mac"; fi
}

# dvui_mac_given MANIFEST: DVUI_MAC_TARGETS holds the Mac job's directory, built from the release's commit.
dvui_mac_given() {
	local dir=${DVUI_MAC_TARGETS:-} want got
	[ -n "$dir" ] && [ -f "$dir/window.inputs" ] && [ -f "$dir/headless.inputs" ] && [ -f "$dir/build.txt" ] ||
		die "release_dvui: arm64mac needs DVUI_MAC_TARGETS=DIR, the dvui-arm64mac/ of the Mac job's artifact (docs/RELEASING.md section 3); a release without the Mac half passes --no-mac"
	want=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["commit"])' "$1") || die "release_dvui: no commit in $1"
	got=$(sed -n 's/^commit //p' "$dir/build.txt")
	[ "${want%-dirty}" = "$got" ] || die "release_dvui: $dir was built from commit ${got:-unknown}, the release is ${want%-dirty}: run the Mac job on this commit"
}

# dvui_target_sizes STAGE: the bytes of each target directory, window and headless.
dvui_target_sizes() {
	local d
	for d in "$1"/targets/* "$1"/headless/targets/* "$1"/gpu/*; do
		echo "[release-dvui] size: ${d#"$1"/}: $(du -sb --apparent-size "$d" | cut -f1) B" >&2
	done
}

# dvui_hash FILE: the content hash of a bundle file name (NAME-HASH.tar.zst).
dvui_hash() {
	local h=${1##*-}
	printf '%s\n' "${h%.tar.zst}"
}

# dvui_one_core STAGE CORE_URL: no header of the stage names a package by a path (a second core,
# or a file outside the bundle), and each main.roc names core by CORE_URL.
dvui_one_core() {
	local f bad=0
	while IFS= read -r f; do
		if grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$f" >&2; then
			echo "release-dvui: $f names a package by a path (a bundle has no path dependency; a second core)" >&2
			bad=1
		fi
		case $f in */main.roc) grep -qF "core: \"$2\"," "$f" || { echo "release-dvui: $f does not name core by $2" >&2; bad=1; } ;; esac
	done < <(find "$1" -name '*.roc' | LC_ALL=C sort)
	[ $bad -eq 0 ]
}

# dvui_target_files STAGE TARGET...: each main.roc of the stage (the root's and headless/'s) lists
# exactly the targets TARGET, and the files of each target's `inputs` are in its targets/
# directory; the GPU platform gpu.roc has the same, and gpu/T/ wgpu-native and gpu/wgpu-native.md.
# roc bundle checks only the root's.
dvui_target_files() {
	python3 -I - "$@" <<'PY'
import os, re, sys
stage, want = sys.argv[1], sorted(sys.argv[2:])
bad, mains = [], 0
for at, _, files in os.walk(stage):
    for main in [os.path.join(at, n) for n in ("main.roc", "gpu.roc") if n in files]:
        mains += 1
        s = open(main).read()
        d = re.search(r'inputs_dir: "([^"]*)"', s)
        listed = re.findall(r"^\t\t([a-z0-9]+): \{\n\t\t\tinputs: \[([^\]]*)\]", s, re.M)
        if sorted(t for t, _ in listed) != want:
            bad.append(f"{main}: the targets are {sorted(t for t, _ in listed)}, not {want}")
        for t, inputs in listed:
            for f in re.findall(r'"([^"]+)"', inputs):
                p = os.path.join(at, d.group(1) if d else "targets/", t, f)
                if not os.path.isfile(p):
                    bad.append(f"{main}: the {t} input {f} is not in the stage ({p})")
if mains != 3:
    bad.append(f"{mains} platform files in the stage, not main.roc, gpu.roc and headless/main.roc")
libs = {"x64glibc": "libwgpu_native.so", "arm64glibc": "libwgpu_native.so", "x64mingw": "wgpu_native.dll", "arm64mac": "libwgpu_native.dylib"}
for p in [os.path.join("gpu", t, libs[t]) for t in want if t in libs] + [os.path.join("gpu", "wgpu-native.md")]:
    if not os.path.isfile(os.path.join(stage, p)):
        bad.append(f"{p} is not in the stage")
for b in bad:
    print("release-dvui:", b, file=sys.stderr)
sys.exit(1 if bad else 0)
PY
}

# dvui_license_check STAGE TARGET...: the license files of the platform bundle of the targets
# TARGET. LICENSE is the repository's (Boink, UPL), THIRD_PARTY_NOTICES.md is there,
# THIRD_PARTY_LICENSES.md has a section for each part and no "license file not found", licenses/
# has glibc's, the LGPL's, LLVM's, Zig's and Joy's texts (mingw-w64's with x64mingw), every file
# of a targets/ directory is one that the licenses of its target cover (each .tbd with the
# generator's header), and the list of the crates of libaccesskit.a is complete
# (scripts/accesskit-licenses.py --verify: a crate missing from THIRD_PARTY_LICENSES.md, or a
# changed text, fails).
dvui_license_check() {
	dvui_license_files "$@" || return 1
	# Every license text that wgpu-native's list names is in the list, in full.
	python3 -I scripts/wgpu_notices.py check "$1/gpu/wgpu-native.md" >&2 || return 1
	# Every crate of libaccesskit.a, and Rust's own texts: the list is regenerated and compared.
	python3 -I scripts/accesskit-licenses.py --verify "$1"
}

# The part of dvui_license_check that needs no cargo.
dvui_license_files() {
	python3 -I - "$@" <<'PY'
import fnmatch, os, sys
st, targets = sys.argv[1], sys.argv[2:]
bad = []
def text(p):
    try:
        return open(os.path.join(st, p), encoding="utf-8").read()
    except OSError:
        bad.append(f"no {p}")
        return ""
if text("LICENSE") != open("LICENSE", encoding="utf-8").read():
    bad.append("LICENSE is not the repository's")
text("THIRD_PARTY_NOTICES.md")
lic = text("THIRD_PARTY_LICENSES.md")
if "license file not found" in lic:
    bad.append("THIRD_PARTY_LICENSES.md: a license file was not found at build time")
texts = ["licenses/LGPL-2.1.txt", "licenses/boink/llvm-LICENSE.TXT", "licenses/boink/zig-LICENSE",
         "licenses/boink/musl-COPYRIGHT", "licenses/joy/LICENSE"]
if any(t.endswith("glibc") for t in targets):
    texts.append("licenses/glibc/LICENSES")
if "x64mingw" in targets:
    texts.append("licenses/boink/mingw-w64-COPYING")
for f in texts:
    if not text(f).strip():
        bad.append(f"{f} is empty")
# For each target, the files of its directory and the section of THIRD_PARTY_LICENSES.md that covers each.
ZIG, MINGW = "## Zig standard library", "## MinGW-w64 runtime and import libraries"
host = {
    "libhost.a": ["## DVUI (MIT)", "## Taffy", "## tls-records", ZIG],
    "libhost-gpu.a": ["## DVUI (MIT)", "## Taffy", "## tls-records", ZIG, "## wgpu-native"],
    "libSDL3.a": ["## SDL 3 (zlib)", "## stb_truetype"],
    "libaccesskit.a": ["## AccessKit", "## AccessKit Rust crates"],
}
glibc = {
    **host,
    "libunwind.a": ["## LLVM libunwind"],
    "crt1.o": ["## GNU C Library start files"],
    "libc_nonshared.a": ["## GNU C Library start files"],
    "lib*.so.*": ["## GNU C Library start files"],
}
covers = {
    "x64glibc": glibc,
    "arm64glibc": glibc,
    "x64mingw": {
        **host,
        "unwind.lib": ["## LLVM libunwind"],
        "compiler_rt.lib": [ZIG],
        "zigc.lib": [ZIG],
        "crt2.obj": [MINGW],
        "*.lib": [MINGW],
    },
    "arm64mac": {**host, "*.tbd": ["## macOS stub libraries"]},
}
seen = 0
for at, _, files in os.walk(st):
    if os.path.basename(os.path.dirname(at)) != "targets":
        continue
    target = os.path.basename(at)
    if target not in targets:
        bad.append(f"{at}: no license covers the target {target} (dvui_license_check)")
        continue
    for f in files:
        seen += 1
        p = os.path.join(at, f)
        heads = next((h for pat, h in covers[target].items() if fnmatch.fnmatch(f, pat)), None)
        if heads is None:
            bad.append(f"{p}: no license covers this file (dvui_license_check)")
            continue
        for h in heads:
            if h not in lic:
                bad.append(f"{p}: THIRD_PARTY_LICENSES.md has no section {h!r}")
        if f.endswith(".tbd"):
            tbd = open(p, encoding="utf-8").read()
            if "# Generated by scripts/macos-stub-gen.py" not in tbd or "# Licence: UPL-1.0" not in tbd:
                bad.append(f"{p} has no license header of the stub generator")
if not text("gpu/wgpu-native.md").strip():
    bad.append("gpu/wgpu-native.md is empty")
if "## Roc builtins" not in lic:
    bad.append("THIRD_PARTY_LICENSES.md has no section for the Roc builtins")
if seen == 0:
    bad.append("no targets/<target>/ file in the stage")
for b in sorted(set(bad)):
    print("release-dvui: license:", b, file=sys.stderr)
if bad:
    sys.exit(1)
print(f"[release-dvui] {st}: the license files cover the {seen} target files", file=sys.stderr)
PY
}

# dvui_rows DIR NAME FILE...: the rows of the bundles FILE (in DIR) in DIR/urls.txt and
# DIR/manifest.json, as scripts/release.sh writes them (the kind from the staged main.roc).
# Rows of the same names are replaced, and an old bundle file of such a row is removed.
dvui_rows() {
	local dir=$1
	shift
	python3 -I - "$dir" "$stage" "$@" <<'PY' || die "release_dvui: the rows of the DVUI bundles were not written"
import hashlib, json, os, re, sys
dir, stage, *pairs = sys.argv[1:]
new = dict(zip(pairs[0::2], pairs[1::2]))
path = os.path.join(dir, "manifest.json")
man = json.load(open(path))
base = man["base_url"].rstrip("/")
for old in [f for f in man["files"] if f["name"] in new and f["file"] != new[f["name"]]]:
    if os.path.exists(os.path.join(dir, old["file"])):
        os.remove(os.path.join(dir, old["file"]))
man["files"] = [f for f in man["files"] if f["name"] not in new]
lines = [l for l in open(os.path.join(dir, "urls.txt")).read().splitlines() if l.split()[0] not in new]
for name, file in new.items():
    url = f"{base}/{file}"
    lines.append(f"{name} {url}")
    head = re.sub(r"(?m)^\s*#.*\n", "", open(os.path.join(stage, name, "main.roc")).read()).split(None, 1)[0]
    if head not in ("platform", "package"):
        sys.exit(f"{name}: main.roc starts with {head!r}, not platform or package")
    data = open(os.path.join(dir, file), "rb").read()
    man["files"].append({"name": name, "kind": head, "hash": file[len(name) + 1:-len(".tar.zst")], "file": file, "url": url,
                         "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
open(os.path.join(dir, "urls.txt"), "w").write("\n".join(lines) + "\n")
with open(path, "w") as f:
    json.dump(man, f, indent=2)
    f.write("\n")
PY
}

# dvui_prefetch: the dependencies of the plain zig builds, then of the -Ddvui ones (zig_prefetch,
# scripts/release-lib.sh: each retried, in capped jobs of its own).
dvui_prefetch() { zig_prefetch && zig_prefetch -Ddvui -Dgpu; }

# dvui_steps: the prefetch of the dependencies (zig_prefetch: retried, its own capped jobs;
# `build` here and in release-platforms.sh runs it directly, not inside a job), then the host
# builds: the headless host alone, then the window host (with -Ddvui; the headless one is then
# cached).
dvui_steps() {
	echo "scripts/release-dvui.sh prefetch"
	echo "tools/zig/zig build dvui-release"
	# -Dgpu: also the GPU host (window-gpu) and wgpu-native; its license list needs cargo.
	echo "tools/zig/zig build dvui-release -Ddvui -Dgpu"
	# Linux arm64, cross-built: both hosts (AccessKit off: no library for it).
	echo "tools/zig/zig build dvui-release -Ddvui -Dgpu -Ddvui-target=aarch64-linux-gnu"
	# Windows x64, cross-built: both hosts. macOS arm64 comes from the Mac job (mac-targets).
	echo "tools/zig/zig build dvui-release -Ddvui -Dgpu -Ddvui-target=x86_64-windows-gnu"
	# The libraries of files, saves, packs and sounds, for each target.
	echo "tools/zig/zig build media-libs"
}

# ---------------------------------------------------------------- the macOS half (bash 3.2 too)
# The frameworks and libraries of SDL3 and AccessKit beyond the roots of macos-stub-gen.py (the
# macOS platform's); --scan finds what this list misses.
DVUI_MAC_ROOTS="usr/lib/libiconv.tbd"
for f in IOKit ForceFeedback CoreVideo CoreAudio CoreHaptics CoreMedia Carbon Metal AudioToolbox AVFoundation GameController CoreBluetooth UniformTypeIdentifiers; do
	DVUI_MAC_ROOTS="$DVUI_MAC_ROOTS System/Library/Frameworks/$f.framework/$f.tbd"
done
DVUI_MAC_MIN=15.0

# dvui_mac_stubs DIR SDK LOG: the .tbd stubs of the archives of DIR into DIR, the generator's
# summary into LOG. A name that no stub has (other than the app's `_roc...`) fails. NM: the nm.
dvui_mac_stubs() {
	local dir=$1 sdk=$2 log=$3 work lib r left n=0 undefined="" defined=""
	local roots=""
	for r in $DVUI_MAC_ROOTS; do roots="$roots --root $r"; done
	work=$(mktemp -d "$TMPDIR/dvui-stubs.XXXXXX")
	for lib in "$dir"/*.a; do
		n=$((n + 1))
		"${NM:-nm}" -g -j -u "$lib" > "$work/u$n" || die "nm -u $lib failed"
		"${NM:-nm}" -g -j -U "$lib" > "$work/d$n" || die "nm -U $lib failed"
		undefined="$undefined $work/u$n"
		defined="$defined $work/d$n"
	done
	# shellcheck disable=SC2086
	python3 -I scripts/macos-stub-gen.py --sdk "$sdk" --out "$work/gen" --layout reexport --header --scan $roots \
		--undefined $undefined --defined $defined > "$work/gen.log" 2>&1 || { cat "$work/gen.log" >&2; die "the stub generator failed for $dir"; }
	cp "$work/gen/stubs.txt" "$log"
	left=$(sed -n '/^not in a stub/,$p' "$log" | sed 1d | grep -v '^  _roc' || true)
	for r in "$work"/gen/*.tbd; do [ ! -f "$r" ] || cp "$r" "$dir/"; done
	rm -rf "$work"
	[ -z "$left" ] || { printf '%s\n' "$left" >&2; die "$dir references names that no stub has (above): add their library to DVUI_MAC_ROOTS"; }
}

# dvui_mac_inputs DIR FILE: the link line of the target directory DIR into FILE: libhost.a, the
# app, the other archives (SDL3, then AccessKit), the stubs.
dvui_mac_inputs() {
	local dir=$1 f
	{
		echo libhost.a
		echo app
		for f in libSDL3.a libaccesskit.a; do [ ! -f "$dir/$f" ] || echo "$f"; done
		for f in "$dir"/*.tbd; do [ ! -f "$f" ] || echo "${f##*/}"; done
	} > "$2"
}

# dvui_mac_targets OUT: see `mac-targets` in the header.
dvui_mac_targets() {
	local out=$1 sdk from=zig-out/dvui-release/aarch64-macos f n
	[ "$(uname -s) $(uname -m)" = "Darwin arm64" ] || die "mac-targets runs on an Apple silicon Mac (the window host needs the macOS SDK)"
	sdk=${MACOS_SDK:-$(xcrun --sdk macosx --show-sdk-path)} || die "no macOS SDK (xcrun)"
	local opts="-Droc=$roc -Ddvui -Dgpu -Ddvui-target=aarch64-macos.$DVUI_MAC_MIN"
	# DVUI, SDL3 and AccessKit are downloads: list the steps first (it fetches them), three tries.
	for n in 1 2 3; do
		# shellcheck disable=SC2086
		if tools/zig/zig build -l $opts > /dev/null; then break; fi
		[ "$n" -lt 3 ] || die "the dependencies were not fetched"
		sleep 10
	done
	rm -rf "$from"
	# shellcheck disable=SC2086
	tools/zig/zig build dvui-release $opts --summary all || die "zig build dvui-release for macOS"
	for f in window/libhost.a window/libSDL3.a window/libaccesskit.a headless/libhost.a window-gpu/libhost.a window-gpu/libwgpu_native.dylib window-gpu/wgpu-native.md; do
		[ -s "$from/$f" ] || die "zig build did not make $from/$f"
	done
	rm -rf "$out"
	mkdir -p "$out/window" "$out/headless" "$out/gpu"
	cp "$from/window/libhost.a" "$from/window/libSDL3.a" "$from/window/libaccesskit.a" "$out/window/"
	cp "$from/headless/libhost.a" "$out/headless/"
	# The GPU host is stubbed with the window host (one stub set); its wgpu-native is loaded at run time.
	cp "$from/window-gpu/libhost.a" "$out/window/libhost-gpu.a"
	cp "$from/window-gpu/libwgpu_native.dylib" "$from/window-gpu/wgpu-native.md" "$out/gpu/"
	chmod -R u+w "$out"
	# RB1: deterministic ar headers, no debug info (and so no build path).
	python3 -I scripts/release-normalize.py "$out/window" "$out/headless" || die "the staged archives were not normalized"
	python3 -I scripts/macos-minos.py "$DVUI_MAC_MIN" "$out"/window/*.a "$out/headless/libhost.a" >&2 || die "an archive needs a newer macOS than $DVUI_MAC_MIN"
	for f in window headless; do
		dvui_mac_stubs "$out/$f" "$sdk" "$out/stubs-$f.txt"
		dvui_mac_inputs "$out/$f" "$out/$f.inputs"
		echo "[release-dvui] mac-targets: $f: $(tr '\n' ' ' < "$out/$f.inputs")" >&2
		grep '^extra root' "$out/stubs-$f.txt" >&2 || true
	done
	{
		echo "commit $(git rev-parse HEAD)"
		echo "sdk $(xcrun --sdk macosx --show-sdk-version 2> /dev/null || echo unknown)"
		echo "zig $(tools/zig/zig version)"
	} > "$out/build.txt"
	(cd "$out" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do printf '%9s  %s\n' "$(wc -c < "$f" | tr -d ' ')" "$f"; done) >&2
	echo "[release-dvui] mac-targets: wrote $out" >&2
}

# dvui_alarm SECONDS CMD...: CMD with a time limit (macOS has no timeout(1)).
dvui_alarm() { perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$@"; }

# dvui_mac_build APP.roc EXE: an arm64mac app, its executable checked (see `mac-check`).
dvui_mac_build() {
	local src=$1 exe=$2 n
	# shellcheck disable=SC2086
	(cd "${src%/*}" && "$roc" build $ROC_LOWER --target=arm64mac --opt=speed --output="$exe" "${src##*/}" > "$exe.log" 2>&1) && [ -x "$exe" ] || { cat "$exe.log" >&2; die "mac-check: roc build ${src##*/} for arm64mac (${exe##*/})"; }
	[ "$(od -An -tx1 -N8 "$exe" | tr -d ' \n')" = cffaedfe0c000001 ] || die "mac-check: ${exe##*/} is not an arm64 Mach-O"
	[ "${DVUI_MAC_LINK_ONLY:-}" != 1 ] || { echo "[release-dvui] mac-check: ${exe##*/}: links ($(wc -c < "$exe" | tr -d ' ') B)"; return 0; }
	codesign -v "$exe" || die "mac-check: codesign -v ${exe##*/}"
	otool -L "$exe" >&2
	! otool -L "$exe" | sed 1d | grep -vE '^[[:space:]]+/(usr/lib|System/Library)/' >&2 || die "mac-check: ${exe##*/} names a library outside /usr/lib and /System/Library"
	n=$(strings -a "$exe" | grep -c -e '/Applications/Xcode' -e 'MacOSX[0-9.]*\.sdk' -e 'CommandLineTools' || true)
	[ "$n" = 0 ] || die "mac-check: ${exe##*/} holds $n SDK or Xcode paths"
	echo "[release-dvui] mac-check: ${exe##*/}: arm64, signed, system libraries only ($(wc -c < "$exe" | tr -d ' ') B)"
}

# dvui_mac_check DIR: see `mac-check` in the header.
dvui_mac_check() {
	local mac w flavor app flavors="headless window"
	mac=$(cd "$1" && pwd) || die "mac-check: no directory $1"
	[ "${DVUI_MAC_LINK_ONLY:-}" != 1 ] || flavors=headless
	w=$ROOT/.tmp/release-dvui/mac-check
	rm -rf "$w"
	mkdir -p "$w/run"
	for flavor in $flavors; do
		DVUI_MAC_TARGETS=$mac scripts/package-dvui.sh platform "$w/pf-$flavor" "$flavor" ../../../../packages/core/main.roc arm64mac || die "mac-check: the $flavor platform"
		for app in counter stdio search; do
			mkdir -p "$w/app-$flavor"
			sed -e "s#\"../../../platforms/dvui/main.roc\"#\"../pf-$flavor/main.roc\"#" -e 's#"../../../packages/#"../../../../packages/#' \
				"examples/dvui/${app}_l3/$app.roc" > "$w/app-$flavor/$app.roc"
			dvui_mac_build "$w/app-$flavor/$app.roc" "$w/run/$app-$flavor"
		done
	done
	# The GPU platform links counter (not run: a window of the session has no check here).
	if [ "${DVUI_MAC_LINK_ONLY:-}" != 1 ]; then
		DVUI_MAC_TARGETS=$mac scripts/package-dvui.sh platform "$w/pf-window" gpu - arm64mac || die "mac-check: the GPU platform"
		sed 's#"../pf-window/main.roc"#"../pf-window/gpu.roc"#' "$w/app-window/counter.roc" > "$w/app-window/counter_gpu.roc"
		dvui_mac_build "$w/app-window/counter_gpu.roc" "$w/run/counter-gpu"
	fi
	if [ "${DVUI_MAC_LINK_ONLY:-}" = 1 ]; then
		echo "[release-dvui] mac-check: link only, nothing was run"
		return 0
	fi
	cp examples/dvui/search_l3/search.test.txt examples/dvui/search_l3/search.test.expected tests/dvui/boinktest/route.txt "$w/run/"
	cd "$w/run"
	export BOINK_LOG=0
	for flavor in $flavors; do
		dvui_alarm 60 "./counter-$flavor" --smoke > "counter-$flavor.ops" || die "mac-check: counter-$flavor --smoke"
		cmp "$ROOT/tests/dvui/smoke/counter.ops" "counter-$flavor.ops" || die "mac-check: counter-$flavor --smoke prints other ops"
		echo "[release-dvui] mac-check: ok counter-$flavor --smoke (output equals counter.ops)"
		BOINK_CHECK=1 dvui_alarm 60 "./stdio-$flavor" --boink-run < "$ROOT/tests/dvui/real/stdio.in" > "stdio-$flavor.out" 2> "stdio-$flavor.err" || { cat "stdio-$flavor.err" >&2; die "mac-check: stdio-$flavor --boink-run"; }
		cmp "$ROOT/tests/dvui/real/stdio.expected" "stdio-$flavor.out" && grep -q '^\[host\] exit check: code 0, live 0,' "stdio-$flavor.err" || { cat "stdio-$flavor.err" >&2; die "mac-check: stdio-$flavor: other output, or no exit check"; }
		echo "[release-dvui] mac-check: ok stdio-$flavor --boink-run (output equals stdio.expected, exit check)"
		dvui_alarm 180 "./search-$flavor" --boink-test search.test.txt --boink-seeds 0..20 --boink-golden search.test.expected --boink-timeout 60 || die "mac-check: search-$flavor --boink-test search.test.txt"
		dvui_alarm 90 "./search-$flavor" --boink-test route.txt --boink-timeout 60 || die "mac-check: search-$flavor --boink-test route.txt"
		echo "[release-dvui] mac-check: ok search-$flavor --boink-test (search.test.txt, route.txt)"
	done
	printf 'expect text label "0"\nclick button#inc\nexpect text label "1"\nscreenshot "%s"\nclose\n' "$w/run/counter.png" > counter.in
	BOINK_CHECK=1 dvui_alarm 60 ./counter-window --input counter.in > counter-window.log 2>&1 || { cat counter-window.log >&2; die "mac-check: the window counter"; }
	cat counter-window.log
	grep -q '(SDL cocoa)' counter-window.log || die "mac-check: the window counter did not use SDL's cocoa driver"
	grep -q '^\[host\] exit check: code 0 ' counter-window.log && ! grep -q 'exit check FAILED' counter-window.log && [ -s counter.png ] || die "mac-check: the window counter: no exit check or no screenshot"
	echo "[release-dvui] mac-check: ok counter-window --input (a cocoa window: a click, a screenshot, exit check)"
	cd "$ROOT"
	echo "[release-dvui] mac-check: all passed"
}

# ---------------------------------------------------------------- the check
# dvui_check RELEASE_DIR: see the header. Fails with the number of failed checks.
# dvui_check_gpu: the part of dvui_check for an app that uses core GpuDevice (`boink build` picks
# gpu.roc and puts wgpu-native beside the program; dvui_check's variables). Each target of the
# bundle links. The x86_64 Linux program starts with no display (SDL offscreen) and loads the
# wgpu-native beside it; with no Vulkan adapter it stops at that step, which also proves it.
dvui_check_gpu() {
	local t lib exe code rc=0 dir=$home/.cache/roc/packages/$h
	mkdir -p "$w/gpu"
	python3 -I - "$w/app/counter.roc" "$w/gpu/gpuapp.roc" <<'PY' || return 1
import sys
s = open(sys.argv[1]).read()
def rep(a, b):
    global s
    assert s.count(a) == 1, a
    s = s.replace(a, b)
rep("import core.Ctx\n", "import core.Ctx\nimport core.Io\nimport core.GpuDevice\n")
rep("init! = |_args, _ctx| { count: 0 }", "init! = |_args, ctx| {\n\tctx.run!(probe!)\n\t{ count: 0 }\n}\n\nprobe! : Io(Model) => Try({}, [Canceled])\nprobe! = |io|\n\tmatch GpuDevice.open!(io) {\n\t\tErr(Canceled) => Err(Canceled)\n\t\t_ => Ok({})\n\t}")
open(sys.argv[2], "w").write(s)
PY
	printf 'expect text label "0"\nclose\n' > "$w/gpu/gpu.in"
	for t in x64glibc arm64glibc x64mingw arm64mac; do
		case " $(sed -n 's/^\t\t\([a-z0-9]*\): {$/\1/p' "$dir/gpu.roc" | tr '\n' ' ')" in *" $t "*) ;; *) continue ;; esac
		lib=libwgpu_native.so
		[ "$t" != x64mingw ] || lib=wgpu_native.dll
		[ "$t" != arm64mac ] || lib=libwgpu_native.dylib
		exe=$w/gpu/$t/gpuapp
		mkdir -p "${exe%/*}"
		if (cd "$w/gpu" && "${renv[@]}" "$BOINK" build --roc=roc --opt=speed --target="$t" --output="$exe" gpuapp.roc > "$exe.log" 2>&1) &&
			cmp -s "$dir/gpu/$t/$lib" "${exe%/*}/$lib" && cmp -s "$dir/gpu/wgpu-native.md" "${exe%/*}/licenses/wgpu-native.md"; then
			echo "[release-dvui] GPU app for $t: boink build picked gpu.roc; wgpu-native and its license list are beside it"
		else
			bad "boink build of a GPU app for $t"
			tail -15 "$exe.log"
			rc=1
		fi
	done
	exe=$w/gpu/x64glibc/gpuapp
	[ -x "$exe" ] || return 1
	grep -q 'BOINK_WGPU_LIB' "$exe" || { bad "the GPU app has not the GPU host inside"; rc=1; }
	(cd / && "${hl[@]}" SDL_VIDEO_DRIVER=offscreen BOINK_GPU_FALLBACK=1 BOINK_LOG=0 BOINK_CHECK=1 timeout 120 "$exe" --input "$w/gpu/gpu.in" > "$w/gpu/run.out" 2> "$w/gpu/run.err") && code=0 || code=$?
	if [ "$code" -eq 0 ] && grep -q '^\[host\] gpu: window 1 shown' "$w/gpu/run.err"; then
		echo "[release-dvui] GPU app: draws with the wgpu-native beside it (SDL offscreen)"
	elif grep -q 'no adapter' "$w/gpu/run.err"; then
		echo "[release-dvui] GPU app: wgpu-native beside it loads (no Vulkan adapter here, so no window)"
	else
		bad "the GPU app did not start: exit $code"
		tail -12 "$w/gpu/run.err"
		rc=1
	fi
	return $rc
}

dvui_check() {
	local rel w home url core_url dvui_url h f fails=0 app exe
	rel=$(cd "$1" && pwd) || die "check: no release directory $1"
	w=$ROOT/.tmp/release-dvui/check
	rm -rf "$w"
	mkdir -p "$w/app" "$w/bin"
	home=$w/home
	url=$(url_of roc-boink-dvui-platform "$rel") || die "$rel/urls.txt has no roc-boink-dvui-platform"
	core_url=$(url_of roc-boink-core "$rel") || die "$rel/urls.txt has no roc-boink-core"
	dvui_url=$(url_of roc-boink-dvui "$rel") || die "$rel/urls.txt has no roc-boink-dvui"
	f=${url##*/}
	h=$(dvui_hash "$f")
	bad() { echo "[release-dvui] FAIL: $*"; fails=$((fails + 1)); }
	# The apps under header-dvui.roc: their bodies after the header (the examples' imports of
	# `dvui` and `core` stay as they are).
	for app in counter stdio lines; do
		{ cat "$rel/header-dvui.roc"; sed '1,/^}$/d' "examples/dvui/${app}_l3/$app.roc"; } > "$w/app/$app.roc"
	done
	mkdir -p "$w/app/tpl"
	cp examples/dvui/counter/Counter.boink examples/dvui/counter/counter.txt "$w/app/tpl/"
	{ cat "$rel/header-dvui.roc"; sed '1,/^}$/d' examples/dvui/counter/app.roc; } > "$w/app/tpl/app.roc"
	# check_platform (release-lib.sh): a local server of the release, an empty home, every bundle
	# fetched by its kind, then `roc build` of counter, which names the release URLs.
	check_platform "$home" "$w/serve" "$rel" roc-boink-dvui-platform "$w/app/counter.roc" || die "check_platform of roc-boink-dvui-platform"
	echo "[release-dvui] check_platform built counter (header-dvui.roc) on the URL from a fresh Roc cache"
	echo "[release-dvui] size: $f: $(stat -c %s "$rel/$f") B download, $(du -sb --apparent-size "$home/.cache/roc/packages/$h" | cut -f1) B expanded in the Roc cache; ${dvui_url##*/}: $(stat -c %s "$rel/${dvui_url##*/}") B"
	[ -f "$home/.cache/roc/packages/$h/headless/main.roc" ] || bad "the bundle has no headless/main.roc"
	ln -sf "$roc" "$w/bin/roc"
	local -a renv=(env -i PATH="$w/bin:/usr/bin:/bin" HOME="$home" XDG_CACHE_HOME="$home/.cache" TMPDIR="$TMPDIR")
	local -a hl=(env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS)
	local headless=$home/.cache/roc/packages/$h/headless/main.roc
	# The builds: plain roc (window), roc with the replacement by hand (headless), boink build
	# --headless (headless), boink build of the .boink app (window).
	for app in counter stdio; do
		if (cd "$w/app" && "${renv[@]}" roc build $ROC_LOWER --opt=speed --output="$w/$app.window" "$app.roc" > "$w/$app.window.log" 2>&1) && [ -x "$w/$app.window" ]; then :; else
			bad "roc build $app.roc (window)"
			tail -15 "$w/$app.window.log"
		fi
	done
	for app in counter lines; do
		if (cd "$w/app" && "${renv[@]}" roc build $ROC_LOWER --opt=speed --replace-dep "$url" "$headless" --output="$w/$app.headless" "$app.roc" > "$w/$app.headless.log" 2>&1) && [ -x "$w/$app.headless" ]; then :; else
			bad "roc build --replace-dep $app.roc (headless)"
			tail -15 "$w/$app.headless.log"
		fi
	done
	# The other targets the platform has: the same builds link (nothing here can run them).
	local target magic have
	have=$(sed -n 's/^\t\t\([a-z0-9]*\): {$/\1/p' "$home/.cache/roc/packages/$h/main.roc" | tr '\n' ' ')
	for target in arm64glibc x64mingw arm64mac; do
		case " $have " in *" $target "*) ;; *) echo "[release-dvui] skip: the platform has no $target"; continue ;; esac
		for app in counter.window counter.headless; do
			local dep=()
			[ "${app#counter.}" = window ] || dep=(--replace-dep "$url" "$headless")
			exe=$w/$app.$target
			if (cd "$w/app" && "${renv[@]}" roc build $ROC_LOWER --opt=speed --target="$target" "${dep[@]}" --output="$exe" counter.roc > "$exe.log" 2>&1) && [ -f "$exe" ]; then
				magic=$(od -An -tx1 -N8 "$exe" | tr -d ' \n')
				case $target in
				arm64glibc) readelf -h "$exe" | grep -q 'Machine:.*AArch64' || bad "$app.$target is not an AArch64 executable" ;;
				x64mingw) case $magic in 4d5a*) ;; *) bad "$app.$target is not a PE executable" ;; esac ;;
				arm64mac) [ "$magic" = cffaedfe0c000001 ] || bad "$app.$target is not an arm64 Mach-O" ;;
				esac
				if [ "${app#counter.}" = window ]; then
					dvui_has_sdl "$exe" || bad "$app.$target has no SDL inside"
				else
					! dvui_has_sdl "$exe" || bad "$app.$target (headless) has SDL inside"
				fi
				echo "[release-dvui] $app for $target: links ($(stat -c %s "$exe") B, not run)"
			else
				bad "roc build --target=$target counter.roc ($app)"
				tail -15 "$exe.log"
			fi
		done
	done
	if [ -n "${BOINK:-}" ]; then
		if (cd "$w/app" && "${renv[@]}" "$BOINK" build --roc=roc --opt=speed --headless --output="$w/counter.boink-headless" counter.roc > "$w/counter.boink-headless.log" 2>&1) && [ -x "$w/counter.boink-headless" ]; then :; else
			bad "boink build --headless counter.roc"
			tail -15 "$w/counter.boink-headless.log"
		fi
		# boink reads the DVUI target from the URL (stage.zig `urlPlatform`).
		if (cd "$w/app/tpl" && "${renv[@]}" "$BOINK" build --roc=roc --opt=speed --output="$w/tpl-counter.window" app.roc > "$w/tpl-counter.window.log" 2>&1) && [ -x "$w/tpl-counter.window" ]; then :; else
			bad "boink build of examples/dvui/counter (window)"
			tail -15 "$w/tpl-counter.window.log"
		fi
	else
		echo "[release-dvui] skip: boink build --headless and the .boink app (set BOINK to a boink)"
	fi
	[ -z "${BOINK:-}" ] || dvui_check_gpu || fails=$((fails + 1))
	# The runs, headless (no display, no D-Bus session).
	for exe in counter.window counter.headless counter.boink-headless; do
		[ -x "$w/$exe" ] || continue
		if (cd / && "${hl[@]}" timeout 30 "$w/$exe" --smoke > "$w/$exe.ops" 2> "$w/$exe.err") && grep -q '^live 0$' "$w/$exe.ops"; then
			echo "[release-dvui] $exe --smoke: template ops, live 0"
		else
			bad "$exe --smoke"
			tail -5 "$w/$exe.ops" "$w/$exe.err"
		fi
	done
	if [ -x "$w/counter.window" ] && [ -x "$w/counter.headless" ] && ! cmp -s "$w/counter.window.ops" "$w/counter.headless.ops"; then
		bad "counter --smoke: the window and the headless builds print other ops"
	fi
	if [ -x "$w/stdio.window" ]; then
		local got code
		got=$(printf 'one\ntwo\n' | "${hl[@]}" BOINK_CHECK=1 BOINK_LOG=0 timeout 30 "$w/stdio.window" --boink-run 2> "$w/stdio.err") && code=0 || code=$?
		if [ "$code" -ne 0 ] || [ "$got" != "$(printf 'ONE\nTWO')" ] || ! grep -q 'exit check: code 0, live 0' "$w/stdio.err"; then
			bad "stdio --boink-run (window build): exit $code, output: $got"
			cat "$w/stdio.err"
		else
			echo "[release-dvui] stdio --boink-run (window build, no window): output and exit check pass"
		fi
	fi
	if [ -x "$w/lines.headless" ]; then
		if "${hl[@]}" BOINK_CHECK=1 BOINK_LOG=0 timeout 30 "$w/lines.headless" --boink-run < /dev/null > "$w/lines.out" 2> "$w/lines.err" && [ ! -s "$w/lines.out" ]; then
			echo "[release-dvui] lines --boink-run (headless build, empty input): exit 0"
		else
			bad "lines --boink-run (headless build)"
			cat "$w/lines.err"
		fi
	fi
	if [ -x "$w/tpl-counter.window" ]; then
		if (cd "$w/app/tpl" && "${hl[@]}" timeout 60 "$w/tpl-counter.window" --boink-test counter.txt > "$w/tpl-counter.out" 2>&1); then
			echo "[release-dvui] tpl-counter (boink build, window build): its script passes"
		else
			bad "tpl-counter --boink-test counter.txt"
			tail -12 "$w/tpl-counter.out"
		fi
	fi
	# Window against headless: SDL inside the one, not in the other; no debug info; sizes.
	for exe in counter.window stdio.window tpl-counter.window; do
		[ -x "$w/$exe" ] || continue
		dvui_has_sdl "$w/$exe" || bad "$exe has no SDL inside"
	done
	for exe in counter.headless lines.headless counter.boink-headless; do
		[ -x "$w/$exe" ] || continue
		! dvui_has_sdl "$w/$exe" || bad "$exe (headless) has SDL inside"
	done
	for exe in "$w"/*.window "$w"/*.headless "$w"/*.boink-headless; do
		[ -x "$exe" ] || continue
		local dsize
		dsize=$(readelf -S -W "$exe" | awk '$2 == ".debug_info" { print $6 }')
		if [ -n "$dsize" ] && [ "$((16#$dsize))" -ne 0 ]; then bad "${exe##*/} has debug info ($((16#$dsize)) B)"; fi
		strip -o "$exe.stripped" "$exe"
		echo "[release-dvui] size: ${exe##*/}: $(stat -c %s "$exe") B ($(stat -c %s "$exe.stripped") B stripped)"
	done
	local hs ws
	for exe in counter.headless counter.boink-headless; do
		[ -f "$w/$exe.stripped" ] && [ -f "$w/counter.window.stripped" ] || continue
		hs=$(stat -c %s "$w/$exe.stripped")
		ws=$(stat -c %s "$w/counter.window.stripped")
		# The headless host has no SDL, DVUI or AccessKit: a fourth of the window build at most.
		[ $((hs * 4)) -le "$ws" ] || bad "$exe: $hs B stripped, not a fourth of the window build's $ws B"
	done
	if [ -f "$w/counter.boink-headless.stripped" ] && [ -f "$w/counter.headless.stripped" ] && ! cmp -s "$w/counter.boink-headless.stripped" "$w/counter.headless.stripped"; then
		bad "boink build --headless is not the build with the replacement by hand"
	fi
	[ $fails -eq 0 ] || { echo "[release-dvui] $fails check(s) failed"; return 1; }
	echo "[release-dvui] check: all passed"
}

# dvui_has_sdl EXE: SDL's code is in the executable (its window functions' names: SDL keeps
# them as strings for its dynamic API table, also in a stripped build).
dvui_has_sdl() { grep -aq 'SDL_CreateWindow' "$1"; }

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	. "$(dirname "$0")/roc-env.sh"
	set -euo pipefail
	# Bash 4.4 (macOS has 3.2: the mac-* modes run there).
	shopt -s inherit_errexit 2> /dev/null || true
	ROOT=$(cd "$(dirname "$0")/.." && pwd)
	cd "$ROOT"
	export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
	mkdir -p "$TMPDIR" .tmp/release-dvui
	roc=${ROC:-$ROOT/tools/roc/roc}
	case $roc in /*) ;; *) roc=$ROOT/$roc ;; esac
	# shellcheck source=scripts/release-lib.sh
	. scripts/release-lib.sh
	die() { echo "release-dvui: $*" >&2; exit 1; }
	cmd=${1:-}
	case $cmd in
	steps) dvui_steps ;;
	prefetch) dvui_prefetch || die "prefetch: the dependencies were not fetched" ;;
	build)
		while IFS= read -r line; do
			echo "[release-dvui] build: $line" >&2
			case $line in *" prefetch") dvui_prefetch || die "prefetch failed"; continue ;; esac
			# shellcheck disable=SC2086
			scripts/job.sh heavy --peak -- $line || die "$line failed"
		done < <(dvui_steps)
		;;
	mac-targets)
		[ $# -eq 2 ] || die "mac-targets OUT_DIR"
		dvui_mac_targets "$2"
		;;
	mac-check)
		[ $# -eq 2 ] && [ -f "$2/headless.inputs" ] || die "mac-check DIR (the directory of mac-targets)"
		dvui_mac_check "$2"
		;;
	check)
		[ $# -eq 2 ] && [ -f "$2/urls.txt" ] || die "check RELEASE_DIR (a directory with urls.txt)"
		serve_pid=
		trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true' EXIT
		dvui_check "$2"
		;;
	[0-9]*.[0-9]*.[0-9]*)
		[[ $cmd =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $cmd is not MAJOR.MINOR.PATCH"
		shift
		rel=
		for a in "$@"; do
			case $a in
			--no-mac) export DVUI_NO_MAC=1 ;;
			-*) die "unknown option $a" ;;
			*) [ -z "$rel" ] || die "one RELEASE_DIR only"; rel=$a ;;
			esac
		done
		rel=${rel:-dist/$cmd}
		[ -f "$rel/manifest.json" ] || die "no release in $rel (scripts/release.sh $cmd)"
		rel=$(cd "$rel" && pwd)
		stage=$(mktemp -d "$ROOT/.tmp/release-dvui/stage.XXXXXX")
		home=$stage/home
		serve_pid=
		trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true; rm -rf "$stage"' EXIT
		trap 'exit 143' TERM
		new_home "$home"
		serve_dir "$rel" "$stage"
		release_dvui "$cmd" "$rel"
		echo "The DVUI bundles of $cmd in $rel:" >&2
		grep '^roc-boink-dvui' "$rel/urls.txt"
		;;
	*)
		sed -n '2,/^# defines starts with/p' "$0" | sed 's/^# \{0,1\}//'
		exit 2
		;;
	esac
fi
