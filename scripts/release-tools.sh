#!/usr/bin/env bash
# The boink command of a release as one archive per target (REL3 tools):
#
# | Archive                               | Target (zig)     | Binary       | Format          |
# |---------------------------------------|------------------|--------------|-----------------|
# | boink-VERSION-x86_64-linux.tar.gz     | x86_64-linux     | bin/boink    | ELF x86-64      |
# | boink-VERSION-aarch64-linux.tar.gz    | aarch64-linux    | bin/boink    | ELF aarch64     |
# | boink-VERSION-x86_64-windows.tar.gz   | x86_64-windows   | bin/boink.exe| PE32+ x86-64    |
# | boink-VERSION-aarch64-macos.tar.gz    | aarch64-macos.15 | bin/boink    | Mach-O arm64    |
#
# Each binary is cross-built on Linux with the pinned zig (tools/zig/zig) and the flags of
# scripts/package-blitz.sh's boink_dist: zig/boink/build.zig, -Dcpu=baseline (static, no libc
# on Linux and Windows; libSystem on macOS), -Dstrip, its own cache under .tmp/release-tools.
# zig's linker signs the aarch64-macos binary ad hoc (LC_CODE_SIGNATURE): Apple silicon kills
# an unsigned arm64 binary. Each archive holds bin/boink[.exe], LICENSE, THIRD_PARTY_NOTICES.md
# (only the sections of Zig, musl and LLVM compiler-rt) and licenses/boink/ (their texts,
# zig/boink/licenses/README.md). The archive is deterministic: sorted names, mtime 0, owner
# 0, mode 0755 or 0644, ustar, `gzip -n`; it is made twice and compared with cmp.
#
# The rows: manifest.json has one row of kind "tool" per archive (name boink-TARGET, target,
# file, url, sha256, bytes), and SHA256SUMS a line. urls.txt has no tool row: urls.txt lists
# what an app header names and Roc fetches, and Roc never fetches a tool.
#
# With them goes boink-sound-VERSION-TARGET[.exe], the encoder for the sounds of asset packs, for the
# same targets and x86_64-macos. boink downloads it at the first sound of an app and runs only a
# file with the sha256 in hostlib/opus/pins.zon, so another file never goes into a release. Its rows
# have the kind "sound-tool".
#
#   tools/zig/zig build sound-tools
#       boink-sound for each target, into zig-out/sound/TARGET/ (RELEASE_SOUND_BIN: another folder).
#   scripts/release-tools.sh build [TARGET...]
#       each target's build as its own capped job (scripts/job.sh medium --peak: a cold build
#       peaked at 0.9 to 1.4 GiB, 64 to 152 s; not inside a job of your own). Default: the
#       four targets.
#   scripts/release-tools.sh build-one TARGET
#       one target's build, in the caller's capped job (scripts/ci.sh runs this).
#   scripts/release-tools.sh VERSION OUT_DIR [BASE_URL]
#       after `build`: the four archives into OUT_DIR, their rows into OUT_DIR/manifest.json
#       (made when it is not there; old tool rows are replaced), SHA256SUMS made again, then
#       `check`. BASE_URL: the manifest's base_url, else the GitHub release URL of VERSION.
#   scripts/release-tools.sh archive-one TARGET VERSION OUT_DIR
#       after `build-one TARGET`: that target's archive alone into OUT_DIR, with
#       ARCHIVE.sha256 (`sha256sum` format) beside it; no manifest row. The macOS workflow's
#       Linux job boink-macos-archive makes the aarch64-macos one, and the release-bundle section of the
#       Mac job tests it on the Mac (scripts/release-macos.sh boink-archive).
#   scripts/release-tools.sh check OUT_DIR
#       the checks of the archives that the manifest names: one row per target, its sha256 and
#       bytes; the archive's file list; the binary's format (file(1)); no build-machine path in
#       the binary (the repository root and $HOME); the aarch64-macos binary has
#       LC_CODE_SIGNATURE after tar and extraction; boink.exe imports only kernel32.dll and
#       ntdll.dll (scripts/pe-imports.py, also at the end of build-one); the x86_64-linux boink runs `boink check`
#       of a copy of examples/todomvc with a fresh HOME and Roc cache, and its
#       `boink --version` prints `boink VERSION` (the manifest's version; a build without
#       -Dversion prints `boink dev`).
#
# As a function: source scripts/release-lib.sh and this file, then
# `release_tools VERSION OUT [BASE]` and `tools_check OUT`. They use the caller's `roc` and `die`.
# RELEASE_TOOLS_BIN=DIR takes the binaries from DIR/TARGET/bin (tests/release/tools_test.sh).

TOOLS_TARGETS="x86_64-linux aarch64-linux x86_64-windows aarch64-macos"
TOOLS_MIN_MACOS=15.0
SOUND_TARGETS="$TOOLS_TARGETS x86_64-macos"
TOOLS_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TOOLS_WORK=$TOOLS_ROOT/.tmp/release-tools

tools_exe() { case $1 in *-windows) echo boink.exe ;; *) echo boink ;; esac; }
tools_bin() { echo "${RELEASE_TOOLS_BIN:-$TOOLS_WORK/build}/$1/bin/$(tools_exe "$1")"; }

# tools_build_one TARGET: zig/boink/build.zig for TARGET into .tmp/release-tools/build/TARGET.
tools_build_one() {
  local t=$1 zt out=$TOOLS_WORK/build/$1
  case " $TOOLS_TARGETS " in *" $t "*) ;; *) echo "release-tools: no target $t ($TOOLS_TARGETS)" >&2; return 2 ;; esac
  zt=$t
  [ "$t" != aarch64-macos ] || zt=aarch64-macos.$TOOLS_MIN_MACOS
  rm -rf "$out"
  env ZIG_GLOBAL_CACHE_DIR="$TOOLS_WORK/zig-global-cache" "$TOOLS_ROOT/tools/zig/zig" build --build-file "$TOOLS_ROOT/zig/boink/build.zig" -Dversion="$("$TOOLS_ROOT/scripts/zon-version.sh")" \
    -Dtarget="$zt" -Dcpu=baseline -Dstrip --prefix "$out" --cache-dir "$TOOLS_WORK/cache-$t" >&2 \
    || { echo "release-tools: boink for $t did not build" >&2; return 1; }
  [ -f "$out/bin/$(tools_exe "$t")" ] || { echo "release-tools: no $out/bin/$(tools_exe "$t")" >&2; return 1; }
  if [ "$t" = x86_64-windows ]; then
    tools_pe_imports "$out/bin/boink.exe" || { echo "release-tools: boink.exe imports another DLL" >&2; return 1; }
  fi
  echo "[release-tools] $t: $(stat -c %s "$out/bin/$(tools_exe "$t")") B" >&2
}

# tools_pe_imports FILE: the Windows boink imports only kernel32 and ntdll (the Talon x64win link).
tools_pe_imports() {
  python3 -I "$TOOLS_ROOT/scripts/pe-imports.py" "$1" kernel32.dll ntdll.dll >&2
}

# tools_tar DIR ARCHIVE: DIR's files as a deterministic .tar.gz.
tools_tar() {
  (cd "$1" && find . -mindepth 1 -printf '%P\n' | LC_ALL=C sort | tar --format=ustar --no-recursion --mtime=@0 \
    --owner=0 --group=0 --numeric-owner --mode='u=rwX,go=rX' -cf - -T -) | gzip -9 -n > "$2"
}

# tools_stage TARGET DIR: the files of TARGET's archive.
tools_stage() {
  local t=$1 d=$2 bin
  bin=$(tools_bin "$t")
  [ -f "$bin" ] || die "no $bin: run scripts/release-tools.sh build $t"
  [ "$t" != aarch64-macos ] || tools_macho_signed "$bin" || die "$bin has no ad-hoc signature (zig's linker signs aarch64-macos)"
  rm -rf "$d"
  mkdir -p "$d/bin" "$d/licenses/boink"
  cp "$bin" "$d/bin/"
  chmod 0755 "$d/bin/$(tools_exe "$t")"
  (cd "$TOOLS_ROOT" && notices "$d" --only "Zig standard library and compiler_rt" "musl" "LLVM compiler-rt")
  cp "$TOOLS_ROOT/zig/boink/licenses/README.md" "$TOOLS_ROOT/zig/boink/licenses/zig-LICENSE" \
    "$TOOLS_ROOT/zig/boink/licenses/musl-COPYRIGHT" "$TOOLS_ROOT/zig/boink/licenses/llvm-LICENSE.TXT" "$d/licenses/boink/"
}

# release_tools VERSION OUT [BASE]: the four archives into OUT, made twice and compared, and
# their rows into OUT/manifest.json (kind "tool"; no urls.txt row).
release_tools() {
  local version=$1 out=$2 base=${3:-} t f st=$TOOLS_WORK/stage
  mkdir -p "$out"
  if [ -z "$base" ] && [ -f "$out/manifest.json" ]; then
    base=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["base_url"])' "$out/manifest.json")
  fi
  base=${base:-https://github.com/Karakatiza666/roc-boink/releases/download/$version}
  base=${base%/}
  local -a pairs=()
  for t in $TOOLS_TARGETS; do
    f=boink-$version-$t.tar.gz
    tools_stage "$t" "$st/$t"
    tools_tar "$st/$t" "$out/$f"
    tools_tar "$st/$t" "$st/$f.again"
    cmp "$out/$f" "$st/$f.again" || die "$f is not the same when made twice"
    rm -f "$st/$f.again"
    pairs+=("$t" "$f")
    echo "[release-tools] $f: $(stat -c %s "$out/$f") B" >&2
  done
  for t in $SOUND_TARGETS; do
    f=boink-sound-$version-$t$(sound_exe "$t")
    sound_pinned "${RELEASE_SOUND_BIN:-$TOOLS_ROOT/zig-out/sound}/$t/boink-sound$(sound_exe "$t")" "$t" || die "no boink-sound of $t for the release (tools/zig/zig build sound-tools)"
    install -m 0755 "${RELEASE_SOUND_BIN:-$TOOLS_ROOT/zig-out/sound}/$t/boink-sound$(sound_exe "$t")" "$out/$f"
    pairs+=("$t" "$f")
  done
  tools_rows "$out" "$version" "$base" "${pairs[@]}"
  rm -rf "$st"
}

sound_exe() { case $1 in *-windows) echo .exe ;; esac; }

# sound_pinned FILE TARGET: FILE has the sha256 of TARGET in hostlib/opus/pins.zon.
sound_pinned() {
  local want got
  want=$(sed -n "s/^    \.@\"$2\" = \"\([0-9a-f]\{64\}\)\",\$/\1/p" "$TOOLS_ROOT/hostlib/opus/pins.zon")
  got=$(sha256sum "$1" | cut -d' ' -f1) || return 1
  [ -n "$want" ] && [ "$got" = "$want" ] || { echo "release-tools: $1 has the sha256 $got, and hostlib/opus/pins.zon has ${want:-none} for $2" >&2; return 1; }
}

# tools_rows DIR VERSION BASE TARGET FILE...: the tool rows in DIR/manifest.json.
tools_rows() {
  local dir=$1 version=$2 base=$3 commit nightly
  shift 3
  commit=$(git -C "$TOOLS_ROOT" rev-parse HEAD 2>/dev/null) || commit=unknown
  if [ "$commit" != unknown ]; then
    declare -F release_guard >/dev/null || die "release_guard is not defined (release-lib.sh not sourced): the dirty check did not run"
    commit+=$(release_guard "$TOOLS_ROOT") || die "the tree is dirty"
  fi
  nightly=$("$roc" version) || die "$roc version failed"
  [[ $nightly =~ nightly-[0-9a-z-]+ ]] || die "$roc version names no nightly: $nightly"
  nightly=${BASH_REMATCH[0]}
  python3 -I - "$dir" "$version" "$commit" "${GITHUB_RUN_ID:-}" "$nightly" "$base" "$@" <<'PY' || die "the tool rows were not written"
import hashlib, json, os, sys
dir, version, commit, run, roc, base, *pairs = sys.argv[1:]
path = os.path.join(dir, "manifest.json")
man = json.load(open(path)) if os.path.exists(path) else {"version": version, "commit": commit, "run": run, "roc": roc, "base_url": base, "files": []}
man["files"] = [f for f in man["files"] if f.get("kind") not in ("tool", "sound-tool")]
for target, file in zip(pairs[0::2], pairs[1::2]):
    data = open(os.path.join(dir, file), "rb").read()
    sound = file.startswith("boink-sound-")
    man["files"].append({"name": f"boink-sound-{target}" if sound else f"boink-{target}", "kind": "sound-tool" if sound else "tool", "target": target, "file": file, "url": f"{base}/{file}",
                         "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
with open(path, "w") as f:
    json.dump(man, f, indent=2)
    f.write("\n")
PY
}

# tools_macho_signed FILE: FILE is a 64-bit Mach-O with an LC_CODE_SIGNATURE load command.
tools_macho_signed() {
  python3 -I - "$1" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read()
if d[:4] != b"\xcf\xfa\xed\xfe":
    sys.exit(f"{sys.argv[1]}: not a 64-bit little-endian Mach-O")
ncmds = struct.unpack_from("<I", d, 16)[0]
at, cmds = 32, []
for _ in range(ncmds):
    cmd, size = struct.unpack_from("<II", d, at)
    cmds.append(cmd)
    at += size
if 0x1D not in cmds:
    sys.exit(f"{sys.argv[1]}: no LC_CODE_SIGNATURE load command (Apple silicon kills an unsigned arm64 binary)")
PY
}

# tools_check OUT: the checks of the archives that OUT/manifest.json names (see the top).
tools_check() {
  local out=$1 t f exe w=$TOOLS_WORK/check fails=0 want got kind
  bad() { echo "[release-tools] FAIL: $*" >&2; fails=$((fails + 1)); }
  rm -rf "$w"
  mkdir -p "$w"
  python3 -I - "$out" $TOOLS_TARGETS <<'PY' > "$w/rows" || return 1
import hashlib, json, os, sys
out, *targets = sys.argv[1:]
rows = [f for f in json.load(open(os.path.join(out, "manifest.json")))["files"] if f.get("kind") == "tool"]
by = {r.get("target"): r for r in rows}
bad = [t for t in targets if t not in by]
if bad or len(rows) != len(targets):
    sys.exit(f"release-tools: manifest.json has the tool rows {sorted(by)}, not one of each of {targets}")
for t in targets:
    r = by[t]
    data = open(os.path.join(out, r["file"]), "rb").read()
    if hashlib.sha256(data).hexdigest() != r["sha256"] or len(data) != r["bytes"] or r["url"].rsplit("/", 1)[1] != r["file"]:
        sys.exit(f"release-tools: {r['file']} is not the manifest's (sha256, bytes or url)")
    print(t, r["file"])
PY
  want=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$out/manifest.json") || return 1
  for t in $SOUND_TARGETS; do
    f=boink-sound-$want-$t$(sound_exe "$t")
    sound_pinned "$out/$f" "$t" || bad "$f is not the program that boink runs"
    grep -qF "\"file\": \"$f\"" "$out/manifest.json" || bad "manifest.json has no row of $f"
    if grep -aqF "$TOOLS_ROOT" "$out/$f"; then bad "$f contains the build machine's path $TOOLS_ROOT"; fi
  done
  if [ -f "$out/urls.txt" ] && grep -q '^boink-' "$out/urls.txt"; then bad "urls.txt has a tool row (Roc never fetches a tool)"; fi
  while read -r t f; do
    exe=$(tools_exe "$t")
    mkdir -p "$w/$t"
    tar -xzf "$out/$f" -C "$w/$t" || { bad "$f does not extract"; continue; }
    want=$(printf '%s\n' LICENSE THIRD_PARTY_NOTICES.md bin "bin/$exe" licenses licenses/boink licenses/boink/README.md \
      licenses/boink/llvm-LICENSE.TXT licenses/boink/musl-COPYRIGHT licenses/boink/zig-LICENSE | LC_ALL=C sort)
    got=$(tar -tzf "$out/$f" | sed 's#/$##' | LC_ALL=C sort)
    [ "$got" = "$want" ] || { bad "$f holds other files:"; diff <(echo "$want") <(echo "$got") >&2 || true; }
    [ -x "$w/$t/bin/$exe" ] || { bad "$f: bin/$exe is not executable"; continue; }
    kind=$(file -b "$w/$t/bin/$exe")
    case $t in
    x86_64-linux) [[ $kind == "ELF 64-bit LSB executable, x86-64"*"statically linked"* ]] ;;
    aarch64-linux) [[ $kind == "ELF 64-bit LSB executable, ARM aarch64"*"statically linked"* ]] ;;
    x86_64-windows) [[ $kind == "PE32+ executable"*"x86-64"* ]] ;;
    aarch64-macos) [[ $kind == "Mach-O 64-bit arm64 executable"* ]] ;;
    esac || bad "$f: bin/$exe is $kind"
    if grep -aqF "$TOOLS_ROOT" "$w/$t/bin/$exe"; then bad "$f: bin/$exe contains the build machine's path $TOOLS_ROOT"; fi
    if grep -aqF "$HOME/" "$w/$t/bin/$exe"; then bad "$f: bin/$exe contains the build machine's path $HOME"; fi
    if [ "$t" = x86_64-windows ]; then
      tools_pe_imports "$w/$t/bin/$exe" || bad "$f: bin/$exe imports a DLL other than kernel32.dll and ntdll.dll"
    fi
    if [ "$t" = x86_64-windows ]; then
      tools_pe_imports "$w/$t/bin/$exe" || bad "$f: bin/$exe imports a DLL other than kernel32.dll and ntdll.dll"
    fi
    if [ "$t" = aarch64-macos ]; then
      tools_macho_signed "$w/$t/bin/$exe" || bad "$f: bin/$exe has no ad-hoc signature after extraction"
      python3 -I "$TOOLS_ROOT/scripts/macos-minos.py" "$TOOLS_MIN_MACOS" "$w/$t/bin/$exe" >&2 || bad "$f: bin/$exe does not run on every Mac with macOS $TOOLS_MIN_MACOS"
    fi
    echo "[release-tools] $f: $(stat -c %s "$out/$f") B, bin/$exe $(stat -c %s "$w/$t/bin/$exe") B, $kind" >&2
  done < "$w/rows"
  # The version: tools_build_one passes -Dversion from scripts/zon-version.sh.
  want=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$out/manifest.json") || return 1
  got=$(timeout 30 "$w/x86_64-linux/bin/boink" --version 2>&1) || true
  [ "$got" = "boink $want" ] || bad "x86_64-linux: boink --version printed '$got', not 'boink $want'"
  # The x86_64 Linux boink checks a copy of examples/todomvc (its paths made right for the
  # copy's place) with a fresh HOME and Roc cache.
  local app=$w/todomvc up log
  cp -r "$TOOLS_ROOT/examples/todomvc" "$app"
  rm -rf "$app/.boink"
  up=$(realpath --relative-to="$app" "$TOOLS_ROOT")
  sed -i "s|\"\.\./\.\./|\"$up/|" "$app/app.roc"
  mkdir -p "$w/home/.cache"
  if log=$(cd "$app" && env -i PATH=/usr/bin:/bin HOME="$w/home" XDG_CACHE_HOME="$w/home/.cache" TMPDIR="${TMPDIR:-$TOOLS_ROOT/.tmp/tmp}" \
    "$w/x86_64-linux/bin/boink" check --roc="$roc" app.roc 2>&1); then
    echo "[release-tools] x86_64-linux: boink check of a todomvc copy passed (a fresh HOME and Roc cache)" >&2
  else
    printf '%s\n' "$log" | tail -20 >&2
    bad "x86_64-linux: boink check of a todomvc copy"
  fi
  rm -rf "$w"
  [ $fails -eq 0 ]
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  . "$(dirname "$0")/roc-env.sh"
  set -euo pipefail
  shopt -s inherit_errexit
  cd "$TOOLS_ROOT"
  roc=${ROC:-tools/roc/roc}
  roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
  export TMPDIR=${TMPDIR:-$TOOLS_ROOT/.tmp/tmp}
  mkdir -p "$TMPDIR"
  . scripts/release-lib.sh
  die() { echo "release-tools.sh: $*" >&2; exit 1; }
  case ${1:-} in
  build)
    shift
    [ $# -gt 0 ] || tools/zig/zig build sound-tools || die "boink-sound did not build"
    for t in ${@:-$TOOLS_TARGETS}; do
      scripts/job.sh medium --peak -- bash scripts/release-tools.sh build-one "$t" || die "the build of $t failed"
    done
    ;;
  build-one) [ $# -eq 2 ] || die "build-one TARGET"; tools_build_one "$2" ;;
  archive-one)
    [ $# -eq 4 ] || die "archive-one TARGET VERSION OUT_DIR"
    mkdir -p "$4"
    out=$(cd "$4" && pwd)
    f=boink-$3-$2.tar.gz
    tools_stage "$2" "$TOOLS_WORK/stage-one/$2"
    tools_tar "$TOOLS_WORK/stage-one/$2" "$out/$f"
    rm -rf "$TOOLS_WORK/stage-one"
    (cd "$out" && sha256sum "$f" > "$f.sha256")
    echo "[release-tools] $out/$f: $(stat -c %s "$out/$f") B, $(cut -c1-16 "$out/$f.sha256")..." >&2
    ;;
  check) [ $# -eq 2 ] || die "check OUT_DIR"; tools_check "$(cd "$2" && pwd)" || die "the check of the boink archives failed" ;;
  [0-9]*)
    [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $1 is not MAJOR.MINOR.PATCH"
    [ $# -ge 2 ] || die "VERSION OUT_DIR [BASE_URL]"
    # Early: a dirty tree fails in seconds (checked again before the rows).
    declare -F release_guard >/dev/null || die "release_guard is not defined (release-lib.sh not sourced): the dirty check did not run"
    [ "$(git -C "$TOOLS_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)" = unknown ] || release_guard "$TOOLS_ROOT" >/dev/null || die "the tree is dirty"
    mkdir -p "$2"
    out=$(cd "$2" && pwd)
    release_tools "$1" "$out" "${3:-}"
    (cd "$out" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum > SHA256SUMS)
    tools_check "$out" || die "the check of the boink archives failed"
    echo "[release-tools] the boink archives of $1 in $out: passed" >&2
    ;;
  *) sed -n '2,/^TOOLS_TARGETS=/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2 ;;
  esac
fi
