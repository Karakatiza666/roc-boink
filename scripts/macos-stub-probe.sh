#!/bin/bash
# MSP1, the macOS .tbd stub probe (docs/BOINK_CONSOLIDATE.md MSP1; .tmp/design/macos-stub-probe.md).
# The question: can the AppKit platform link and run with no Apple file in it, only stubs we
# generate (scripts/macos-stub-gen.py) and roc's own libSystem.tbd? A probe: it changes no
# shipped SDK or packaging, and the tracked platforms/macos/main.roc is never edited (each
# variant links against a scratch copy of the platform under .tmp/stubprobe/).
#
# Licence note: the generated stubs hold only the install names of the libraries the host
# links and the names of the symbols our own code references. They are generated; no Apple
# file is copied. The SDK is only read, on the Mac, to learn which library exports each name.
# No stub ships in a bundle or a release without the user's word.
#
# usage: scripts/macos-stub-probe.sh --self-test   (Linux or Mac) the generator on the fake SDK
#                                                  and nm listings of tests/macos/stub-probe/:
#                                                  two runs byte-identical, equal to expected/,
#                                                  no unreferenced name in a stub
#        scripts/macos-stub-probe.sh ci            (Mac, the workflow's stubprobe job) the test
#                                                  host, the stubs, then counter_tpl and swap_tpl
#                                                  built and their specs run in three variants:
#                                                  flat    flat stubs in the target's inputs
#                                                  reexport  stubs with re-exported libraries as
#                                                          documents, in the inputs
#                                                  sysroot  flat framework stubs in a scratch
#                                                          targets/macos-sysroot (with a generated
#                                                          libSystem.tbd), the rest in the inputs
#                                                  Everything goes to .tmp/stubprobe/ (summary.md,
#                                                  *.log, the per-stub summaries; never the stubs)
set -uo pipefail
export LC_ALL=C
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
GEN=(python3 -I scripts/macos-stub-gen.py)
FX=tests/macos/stub-probe

self_test() {
	local w=${TMPDIR:-$ROOT/.tmp}/stub-probe-self.$$ fail=0 layout run
	rm -rf "$w"
	mkdir -p "$w"
	for layout in flat reexport; do
		for run in 1 2; do
			"${GEN[@]}" --sdk "$FX/sdk" --out "$w/$layout-$run" --layout "$layout" --libsystem --scan \
				--undefined "$FX/libhost.undefined" "$FX/exe.undefined" --defined "$FX/libhost.defined" > /dev/null ||
				{ echo "macos-stub-probe: self-test FAIL: the generator failed ($layout)"; fail=1; }
		done
		diff -r "$w/$layout-1" "$w/$layout-2" > /dev/null ||
			{ echo "macos-stub-probe: self-test FAIL: two $layout runs differ"; fail=1; }
		diff -r "$FX/expected/$layout" "$w/$layout-1" ||
			{ echo "macos-stub-probe: self-test FAIL: $layout differs from $FX/expected/$layout"; fail=1; }
		# Names the fixtures export but nothing references never reach a stub.
		if grep -r -l -e unused -e x86_only "$w/$layout-1"; then
			echo "macos-stub-probe: self-test FAIL: an unreferenced name is in a $layout stub"
			fail=1
		fi
	done
	rm -rf "$w"
	[ $fail = 0 ] || exit 1
	echo "macos-stub-probe: self-test ok (flat and reexport: deterministic, as expected/, only referenced names)"
}

# --- The Mac job ---------------------------------------------------------------------------
W=.tmp/stubprobe
PF=platforms/macos
APPS="counter_tpl swap_tpl"

say() { echo "$*" | tee -a "$W/summary.md"; }
# The result of a variant (bash 3.2 on the Mac: no associative arrays).
fail_of() { printf -v "R_$1" fail; }

# scratch VARIANT INPUTS...: .tmp/stubprobe/VARIANT/ with the platform (main.roc's arm64mac
# inputs replaced by INPUTS), the packages and the two apps at the same relative places.
scratch() {
	local v=$1 d=$W/$1 list
	shift
	rm -rf "$d"
	mkdir -p "$d/platforms" "$d/examples/macos"
	cp -R "$PF" "$d/platforms/macos"
	rm -rf "$d/platforms/macos/targets" "$d/platforms/macos/sdk"
	mkdir -p "$d/platforms/macos/targets/arm64mac"
	cp "$PF/targets/arm64mac/libhost.a" "$d/platforms/macos/targets/arm64mac/"
	cp -R packages "$d/packages"
	for a in $APPS; do cp -R "examples/macos/$a" "$d/examples/macos/$a"; done
	list=$(printf '"%s", ' "$@")
	list=${list%, }
	python3 -I - "$d/platforms/macos/main.roc" "$list" << 'PY'
import re, sys
p, inputs = sys.argv[1], sys.argv[2]
s = open(p).read()
s2, n = re.subn(r'(arm64mac: \{\n\t+inputs: \["libhost\.a", app)[^\]]*\]', lambda m: m.group(1) + (", " + inputs if inputs else "") + "]", s)
if n != 1:
    sys.exit("macos-stub-probe: the arm64mac inputs line of %s was not found" % p)
open(p, "w").write(s2)
PY
	echo "== $v: scratch main.roc arm64mac:"
	grep -A1 'arm64mac: {' "$d/platforms/macos/main.roc"
}

# build VARIANT APP: boink build with no Apple tool in the environment (DEVELOPER_DIR nowhere, no
# SDKROOT, no Xcode on PATH), then the evidence of the link.
build_app() {
	local v=$1 app=$2 d=$W/$1 exe=$ROOT/$W/$1/$2 code=0
	rm -f "$exe"
	echo "== $v $app: build, env -i with DEVELOPER_DIR=/nonexistent, no SDKROOT"
	(env -i HOME="$HOME" PATH=/usr/bin:/bin DEVELOPER_DIR=/nonexistent TMPDIR="$ROOT/$W/tmp" ROC="$ROOT/tools/roc/roc" \
		sh -c 'echo "xcrun --show-sdk-path in this environment: $(xcrun --show-sdk-path 2>&1 | head -1)"; exec "$@"' sh \
		"$ROOT/zig-out/bin/boink" build --verbose --output="$exe" "$d/examples/macos/$app/app.roc") || code=$?
	if [ $code != 0 ] || [ ! -x "$exe" ]; then
		echo "== $v $app: LINK FAIL (exit $code)"
		return 1
	fi
	echo "== $v $app: linked, $(du -k "$exe" | cut -f1) KB, $(file -b "$exe")"
	echo "== $v $app: otool -L (the load commands: install names only)"
	otool -L "$exe"
	echo "== $v $app: LC_BUILD_VERSION"
	otool -l "$exe" | grep -A5 LC_BUILD_VERSION
	echo "== $v $app: imports by library (nm -m -u)"
	nm -m -u "$exe" | sed -n 's/.*(from \(.*\)).*/\1/p' | sort | uniq -c
	echo "== $v $app: SDK or Xcode paths in the binary: $(strings -a "$exe" | grep -c -e '/Applications/Xcode' -e 'MacOSX[0-9.]*\.sdk' || true)"
}

# run VARIANT APP: every spec of the app on the variant's program (scripts/macos.sh spec, the
# test host's spec mode, as the specs job runs it).
run_specs() {
	local v=$1 app=$2 scm name fails=0
	for scm in examples/macos/$app/specs/*.scm; do
		name=$(basename "$scm" .scm)
		BOINK_EXE="$ROOT/$W/$v/$app" SPEC_TAG="-$v" scripts/macos.sh spec "$app" "$name" < /dev/null || fails=$((fails + 1))
	done
	return $fails
}

variant() { # VARIANT: build and run both apps; one result line per app
	local v=$1 app
	for app in $APPS; do
		if build_app "$v" "$app" > "$W/build-$v-$app.log" 2>&1; then
			if run_specs "$v" "$app" > "$W/spec-$v-$app.log" 2>&1; then
				say "| $v | $app | links | specs pass |"
			else
				say "| $v | $app | links | SPEC FAIL |"
				fail_of $v
			fi
		else
			say "| $v | $app | LINK FAIL | not run |"
			fail_of $v
		fi
		cat "$W/build-$v-$app.log" "$W/spec-$v-$app.log" 2> /dev/null
	done
}

ci() {
	local lib=$PF/targets/arm64mac/libhost.a sdk f v r
	R_flat=ok R_reexport=ok R_sysroot=ok
	rm -rf "$W"
	mkdir -p "$W/tmp" "$W/artifact"
	: > "$W/summary.md"
	say "### MSP1 stub probe ($(sw_vers -productVersion 2> /dev/null), $(xcodebuild -version 2> /dev/null | head -1))"
	if [ "$(cat "$PF/targets/arm64mac/variant" 2> /dev/null)" != test ]; then
		scripts/macos.sh host test > "$W/host.log" 2>&1 || { cat "$W/host.log"; say "host test build FAILED"; return 1; }
	fi
	[ -x zig-out/bin/boink ] || tools/zig/zig build boink > "$W/boink-build.log" 2>&1 || { cat "$W/boink-build.log"; return 1; }
	sdk=$(xcrun --sdk macosx --show-sdk-path)
	nm -g -j -u "$lib" > "$W/libhost.undefined"
	nm -g -j -U "$lib" > "$W/libhost.defined"

	# The stubs; the flat ones twice, for determinism. The SDK is read here only.
	for f in flat-1 flat-2 reexport; do
		"${GEN[@]}" --sdk "$sdk" --out "$W/gen-$f" --layout "${f%-*}" --scan \
			--undefined "$W/libhost.undefined" --defined "$W/libhost.defined" > "$W/gen-$f.log" 2>&1 ||
			{ cat "$W/gen-$f.log"; say "generator FAILED ($f)"; return 1; }
	done
	# The variants and the coverage below read gen-flat: the first run.
	cp -R "$W/gen-flat-1" "$W/gen-flat"
	if diff -r "$W/gen-flat-1" "$W/gen-flat-2" > "$W/determinism.log" 2>&1; then
		say "determinism: two flat runs byte-identical ($(cd "$W/gen-flat-1" && shasum -a 256 *.tbd | shasum -a 256 | cut -c1-16))"
	else
		say "determinism: FAIL (two flat runs differ)"
		fail_of flat
	fi
	say ""
	say '```'
	cat "$W/gen-flat-1/stubs.txt" "$W/gen-reexport/stubs.txt" | tee -a "$W/summary.md"
	say '```'
	# (c) coverage: the Swift symbols by the overlay check (re-exports followed), every name by the
	# generator (what is in no stub must be the app's: _roc...).
	for v in flat reexport; do
		if scripts/macos-overlay-check.sh "$lib" "$W/gen-$v" > "$W/overlay-check-$v.log" 2>&1; then
			say "coverage $v: $(tail -1 "$W/overlay-check-$v.log")"
		else
			say "coverage $v: overlay check FAIL"
			fail_of $v
		fi
		cat "$W/overlay-check-$v.log"
		f=$(sed -n '/^not in a stub/,$p' "$W/gen-$v/stubs.txt" | sed 1d | grep -v '^  _roc' | wc -l | tr -d ' ')
		say "coverage $v: names in no stub other than the app's _roc...: $f"
		[ "$f" = 0 ] || fail_of $v
	done

	say ""
	say "| variant | app | (a) link | (b) specs |"
	say "|---|---|---|---|"
	# (i) the stubs in the target's inputs.
	for v in flat reexport; do
		(cd "$W/gen-$v" && ls *.tbd) > "$W/inputs-$v.txt"
		scratch "$v" $(cat "$W/inputs-$v.txt") > "$W/scratch-$v.log" 2>&1 || { cat "$W/scratch-$v.log"; fail_of $v; continue; }
		cp "$W/gen-$v"/*.tbd "$W/$v/platforms/macos/targets/arm64mac/"
		cat "$W/scratch-$v.log"
		variant "$v"
	done
	# (ii) a scratch targets/macos-sysroot: the framework stubs where roc's -framework discovery
	# finds them, a generated libSystem.tbd (roc needs usr/lib/libSystem.tbd to take the sysroot,
	# and then does not add its own), libobjc and the Swift libraries in the inputs. libSystem's
	# names: libhost.a's and the flat program's imports.
	local imports=()
	for f in $APPS; do [ -x "$W/flat/$f" ] && nm -u "$W/flat/$f" > "$W/imports-$f.txt" && imports+=("$W/imports-$f.txt"); done
	"${GEN[@]}" --sdk "$sdk" --out "$W/gen-sysroot" --layout flat --libsystem --scan \
		--undefined "$W/libhost.undefined" ${imports[@]+"${imports[@]}"} --defined "$W/libhost.defined" > "$W/gen-sysroot.log" 2>&1 ||
		{ cat "$W/gen-sysroot.log"; fail_of sysroot; }
	if [ "$R_sysroot" = ok ]; then
		local libs=() sr=$W/sysroot/platforms/macos/targets/macos-sysroot
		for f in "$W/gen-sysroot"/lib*.tbd; do
			case $(basename "$f") in libSystem.tbd) ;; *) libs+=("$(basename "$f")") ;; esac
		done
		scratch sysroot ${libs[@]+"${libs[@]}"} > "$W/scratch-sysroot.log" 2>&1 || fail_of sysroot
		cat "$W/scratch-sysroot.log"
		for f in ${libs[@]+"${libs[@]}"}; do cp "$W/gen-sysroot/$f" "$W/sysroot/platforms/macos/targets/arm64mac/"; done
		mkdir -p "$sr/usr/lib"
		cp "$W/gen-sysroot/libSystem.tbd" "$sr/usr/lib/"
		for f in "$W/gen-sysroot"/*.tbd; do
			case $(basename "$f") in lib*) continue ;; esac
			v=$(basename "$f" .tbd)
			mkdir -p "$sr/System/Library/Frameworks/$v.framework"
			cp "$f" "$sr/System/Library/Frameworks/$v.framework/$v.tbd"
		done
		echo "== sysroot: the scratch targets/macos-sysroot"
		(cd "$sr" && find . -type f | sort)
		variant sysroot
	fi

	# The artifact: the per-stub summaries (install name, bytes, counts by kind, documents, sha256)
	# and the logs. Never the stubs themselves: publishing them needs the user's word, and no log
	# prints their symbol lists (only counts, and the names a failed link reports).
	for v in flat reexport sysroot; do
		[ -f "$W/gen-$v/stubs.txt" ] && cp "$W/gen-$v/stubs.txt" "$W/artifact/$v-stubs.txt"
	done
	cp "$W"/*.log "$W/summary.md" "$W/artifact/" 2> /dev/null
	say ""
	say "stub sizes (flat): $(cd "$W/gen-flat-1" && wc -c *.tbd | tail -1 | awk '{print $1}') bytes in $(cd "$W/gen-flat-1" && ls *.tbd | wc -l | tr -d ' ') stubs"
	for v in flat reexport sysroot; do r=R_$v; say "MSP1 $v: ${!r}"; done
	[ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat "$W/summary.md" >> "$GITHUB_STEP_SUMMARY"
	# The job is red only when no placement passes (a) to (c).
	[ "$R_flat" = ok ] || [ "$R_reexport" = ok ] || [ "$R_sysroot" = ok ]
}

case "${1:-}" in
--self-test) self_test ;;
ci) ci ;;
*)
	sed -n '2,29p' "$0" | sed 's/^# \{0,1\}//'
	exit 2
	;;
esac
