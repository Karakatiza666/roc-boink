#!/usr/bin/env bash
# The boink tool platform on macOS (TL1; platforms/boink-tool, scripts/release-boink-tool.sh).
# Talon runs `roc build --opt=speed` of the app bundle on the user's Mac; roc links the app with
# its own lld and libSystem.tbd (no SDK) into the boink executable.
#
#   scripts/boink-tool-mac.sh ci         (on a Mac: the job boinktool of .github/workflows/macos.yml)
#   scripts/boink-tool-mac.sh self-test  (on Linux: the signature check and its mutants)
#
# ci, on an arm64 Mac, with no Apple tool in the build's environment (env -i, DEVELOPER_DIR=/nonexistent):
#
# | Row | What                                                                                   |
# |-----|----------------------------------------------------------------------------------------|
# | 1   | the hosts arm64mac and x64mac (zig build boink-tool-host-<target>)                      |
# | 2   | roc build --opt=speed --target=arm64mac of platforms/boink-tool/app: it links            |
# | 3   | otool -L: /usr/lib/libSystem.B.dylib only                                                |
# | 4   | codesign -v prints nothing and exits 0; macho-adhoc-check.py passes                      |
# | 5   | mutant: the copy with its signature removed fails codesign -v and macho-adhoc-check.py   |
# | 6   | boink --version prints `boink <version of build.zig.zon>`                                |
# | 7   | boink check, gen and emit of a copy of examples/todomvc_tpl; the files equal those of    |
# |     | the archived boink (zig/boink/build.zig, aarch64-macos.15 as scripts/release-tools.sh)  |
# | 8   | x64mac: roc build --target=x64mac links; with Rosetta (arch -x86_64) rows 6 and 7 run too, |
# |     | without it the summary says "link only"                                                 |
#
# The summary is .tmp/boink-tool-mac/summary.md, the logs .tmp/boink-tool-mac/*.log (no binary
# leaves the runner).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
W=$ROOT/.tmp/boink-tool-mac
ROC=$ROOT/tools/roc/roc
ZIG=$ROOT/tools/zig/zig
# macOS has no timeout(1): perl's alarm (exit 142 on expiry).
LIM=(/usr/bin/perl -e 'alarm shift; exec @ARGV or die "exec: $!"')
die() { echo "boink-tool-mac: $*" >&2; exit 1; }
say() { echo "boink-tool-mac: $*" >&2; echo "- $*" >> "$W/summary.md"; }

# build TARGET OUT: roc build of the stub app for TARGET, with no SDK and no Apple tool on PATH.
build() {
  env -i PATH=/usr/bin:/bin HOME="$W/home" TMPDIR="$W/tmp" ROC_CACHE_DIR="$W/roc-cache" DEVELOPER_DIR=/nonexistent \
    "${LIM[@]}" 300 "$ROC" build --opt=speed --no-cache --target="$1" "$ROOT/platforms/boink-tool/app/main.roc" --output="$2" \
    > "$W/link-$1.log" 2>&1 || { cat "$W/link-$1.log" >&2; die "roc build --target=$1 failed"; }
}

# smoke NAME BIN [PREFIX...]: rows 6 and 7 for BIN (run as PREFIX BIN), its copy of todomvc_tpl in $W/NAME.
smoke() {
  local name=$1 bin=$2 got app
  shift 2
  got=$("${LIM[@]}" 30 "$@" "$bin" --version) || die "$name: boink --version failed"
  [ "$got" = "boink $VERSION" ] || die "$name: boink --version printed '$got', not 'boink $VERSION'"
  app=$W/$name/todomvc_tpl
  rm -rf "$W/$name"; mkdir -p "$W/$name/home"
  cp -R "$ROOT/examples/todomvc_tpl" "$app"; rm -rf "$app/.boink"
  # The app names the repository's platform by a relative path: make it name this checkout.
  sed -i.orig "s|\"\.\./\.\./|\"$ROOT/|" "$app/app.roc"; rm -f "$app/app.roc.orig"
  (cd "$app" && env -i PATH=/usr/bin:/bin HOME="$W/$name/home" TMPDIR="$W/tmp" "${LIM[@]}" 300 "$@" "$bin" check --roc="$ROC" app.roc) \
    > "$W/$name-check.log" 2>&1 || { cat "$W/$name-check.log" >&2; die "$name: boink check of todomvc_tpl failed"; }
  (cd "$app" && env -i PATH=/usr/bin:/bin HOME="$W/$name/home" TMPDIR="$W/tmp" "${LIM[@]}" 120 "$@" "$bin" gen .) \
    > "$W/$name-gen.log" 2>&1 || { cat "$W/$name-gen.log" >&2; die "$name: boink gen failed"; }
  (cd "$app" && env -i PATH=/usr/bin:/bin HOME="$W/$name/home" TMPDIR="$W/tmp" "${LIM[@]}" 120 "$@" "$bin" emit TodoMvc.boink) \
    > "$W/$name.emit" 2> "$W/$name-emit.log" || { cat "$W/$name-emit.log" >&2; die "$name: boink emit failed"; }
  say "$name: boink --version: $got; boink check, gen and emit of todomvc_tpl pass"
}

# same NAME: the files of NAME's todomvc_tpl copy and its emit equal those of the archived boink.
same() {
  diff -r "$W/$1/todomvc_tpl" "$W/archived/todomvc_tpl" > "$W/$1-diff.log" 2>&1 || { cat "$W/$1-diff.log" >&2; die "$1: the generated files differ from the archived boink's"; }
  cmp "$W/$1.emit" "$W/archived.emit" || die "$1: boink emit differs from the archived boink's"
  say "$1: the generated files and the emit ($(wc -c < "$W/$1.emit" | tr -d ' ') B) equal the archived boink's"
}

ci() {
  [ "$(uname -s)" = Darwin ] || die "ci runs on a Mac (self-test runs on Linux)"
  rm -rf "$W"; mkdir -p "$W/home" "$W/tmp"
  export TMPDIR=$W/tmp
  VERSION=$(sed -n 's/^    \.version = "\([^"]*\)",$/\1/p' build.zig.zon)
  [ -n "$VERSION" ] || die "build.zig.zon has no .version"
  echo "## boink tool (TL1): roc build of the Talon app on macOS" > "$W/summary.md"
  local t
  for t in arm64mac x64mac; do
    "${LIM[@]}" 600 "$ZIG" build "boink-tool-host-$t" > "$W/host-$t.log" 2>&1 || { cat "$W/host-$t.log" >&2; die "zig build boink-tool-host-$t failed"; }
    say "row 1: $t: libhost.a $(wc -c < "platforms/boink-tool/targets/$t/libhost.a" | tr -d ' ') B"
  done
  build arm64mac "$W/bin/boink"
  say "row 2: arm64mac: roc build links, $(wc -c < "$W/bin/boink" | tr -d ' ') B"
  otool -L "$W/bin/boink" | tail -n +2 | awk '{print $1}' > "$W/dylibs-arm64mac.txt"
  [ "$(cat "$W/dylibs-arm64mac.txt")" = /usr/lib/libSystem.B.dylib ] || { cat "$W/dylibs-arm64mac.txt" >&2; die "arm64mac: links more than libSystem"; }
  say "row 3: arm64mac: otool -L: /usr/lib/libSystem.B.dylib only"
  local out
  out=$(codesign -v "$W/bin/boink" 2>&1) || die "arm64mac: codesign -v failed: $out"
  [ -z "$out" ] || die "arm64mac: codesign -v printed: $out"
  python3 -I scripts/macho-adhoc-check.py "$W/bin/boink" >&2 || die "arm64mac: macho-adhoc-check.py failed"
  say "row 4: arm64mac: codesign -v prints nothing; macho-adhoc-check.py passes"
  cp "$W/bin/boink" "$W/bin/unsigned"
  codesign --remove-signature "$W/bin/unsigned" || die "codesign --remove-signature failed"
  if codesign -v "$W/bin/unsigned" 2> "$W/unsigned.err"; then die "mutant: codesign -v passes the unsigned copy"; fi
  if python3 -I scripts/macho-adhoc-check.py "$W/bin/unsigned" 2>> "$W/unsigned.err"; then die "mutant: macho-adhoc-check.py passes the unsigned copy"; fi
  rm -f "$W/bin/unsigned"
  say "row 5: mutant: the unsigned copy fails codesign -v and macho-adhoc-check.py, as wanted"
  # The archived boink, as scripts/release-tools.sh build-one aarch64-macos makes it.
  "${LIM[@]}" 600 "$ZIG" build --build-file "$ROOT/zig/boink/build.zig" -Dversion="$("$ROOT/scripts/zon-version.sh")" -Dtarget=aarch64-macos.15 -Dcpu=baseline -Dstrip \
    --prefix "$W/archived-build" --cache-dir "$W/archived-cache" > "$W/archived-build.log" 2>&1 \
    || { cat "$W/archived-build.log" >&2; die "the archived boink did not build"; }
  smoke archived "$W/archived-build/bin/boink"
  smoke arm64mac "$W/bin/boink"
  say "row 6: see the lines above"
  same arm64mac
  say "row 7: arm64mac: equal to the archived boink"
  build x64mac "$W/bin/boink-x64"
  say "row 8: x64mac: roc build links, $(wc -c < "$W/bin/boink-x64" | tr -d ' ') B"
  if arch -x86_64 /usr/bin/true 2> /dev/null; then
    smoke x64mac "$W/bin/boink-x64" arch -x86_64
    same x64mac
    say "row 8: x64mac under Rosetta: equal to the archived boink"
  else
    say "row 8: x64mac: link only (no Rosetta on this runner)"
  fi
  rm -rf "$W/bin" "$W/archived-build" "$W/archived-cache" "$W/roc-cache"
  say "ok"
}

# self-test, on Linux: the arm64mac app of the committed rows passes macho-adhoc-check.py, and
# its mutants fail: a changed page, and the signature's load command taken away (unsigned).
self_test() {
  W=$ROOT/.tmp/boink-tool-mac-self-test
  rm -rf "$W"; mkdir -p "$W/home" "$W/tmp"
  export TMPDIR=$W/tmp
  echo "## boink-tool-mac self-test" > "$W/summary.md"
  [ -f platforms/boink-tool/targets/arm64mac/libhost.a ] || die "no platforms/boink-tool/targets/arm64mac/libhost.a: run tools/zig/zig build boink-tool-host-arm64mac"
  build arm64mac "$W/boink"
  python3 -I scripts/macho-adhoc-check.py "$W/boink" >&2 || die "the arm64mac app has no valid ad-hoc signature"
  say "the arm64mac app linked by roc has a valid ad-hoc signature"
  local fails=0
  python3 -I - "$W/boink" "$W/changed" "$W/unsigned" <<'EOF'
import struct, sys
d = bytearray(open(sys.argv[1], "rb").read())
c = bytearray(d)
c[0x4000 + 100] ^= 0xFF  # a byte of the second page: its hash no longer matches
open(sys.argv[2], "wb").write(c)
off = 32
for _ in range(struct.unpack_from("<I", d, 16)[0]):
    cmd, size = struct.unpack_from("<II", d, off)
    if cmd == 0x1D:  # LC_CODE_SIGNATURE -> an unknown command: the binary has no signature
        struct.pack_into("<I", d, off, 0x7FFF)
        break
    off += size
else:
    sys.exit("no LC_CODE_SIGNATURE")
open(sys.argv[3], "wb").write(d)
EOF
  local m
  for m in changed unsigned; do
    if "${LIM[@]}" 60 python3 -I scripts/macho-adhoc-check.py "$W/$m" 2> "$W/$m.err"; then
      say "mutant $m: macho-adhoc-check.py passes it: FAIL"; fails=$((fails + 1))
    else
      say "mutant $m: fails, as wanted: $(head -1 "$W/$m.err")"
    fi
  done
  rm -f "$W/boink" "$W/changed" "$W/unsigned"
  [ "$fails" = 0 ] || die "self-test: $fails mutants passed"
  say "self-test ok"
}

case ${1:-} in
ci) ci ;;
self-test) self_test ;;
*) die "usage: scripts/boink-tool-mac.sh ci|self-test" ;;
esac
