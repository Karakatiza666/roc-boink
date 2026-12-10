#!/usr/bin/env bash
# boink as a Talon tool (TL1): `tln tool install Karakatiza666/roc-boink/boink@VERSION`.
#
# | Bundle          | Kind     | From                        | Holds                                     |
# |-----------------|----------|-----------------------------|-------------------------------------------|
# | roc-boink-tool  | platform | platforms/boink-tool        | main.roc, targets/<target>/libhost.a (boink with Zig's start code), LICENSE, THIRD_PARTY_NOTICES.md |
# | boink           | app      | platforms/boink-tool/app    | main.roc (names roc-boink-tool by its release URL, and the `roc:` pin), LICENSE |
#
# Talon takes the one asset `boink-<hash>.tar.zst` of the release, runs `roc build --opt` of
# its main.roc and installs the executable as `boink`.
#
# TARGETS is a list of Roc targets (default: every target of platforms/boink-tool/main.roc). It
# must equal the targets of main.roc: each one's host (platforms/boink-tool/targets/<target>/
# libhost.a, `tools/zig/zig build boink-tool-host-<target>`) goes into the platform bundle, and
# a target that main.roc names with no host would fail on a user's machine.
#
# As a script (from any directory):
#   scripts/release-boink-tool.sh [version] [base_url] [out_dir] [targets]   (an empty argument: the default)
# with the defaults of scripts/release.sh (scripts/zon-version.sh, the GitHub release URL, dist/<version>).
#
#   scripts/release-boink-tool.sh check OUT_DIR VERSION
#       the check of the two bundles in OUT_DIR (boink_tool_check below).
#
# As a function: source scripts/release-lib.sh and this file, then
# `release_boink_tool VERSION BASE [TARGETS]` and `boink_tool_check OUT VERSION WORK`.
# It uses the caller's `stage`, `new`, `home`, `die` and the local server of `new` (serve_dir).

. "$(dirname "${BASH_SOURCE[0]}")/talon-lib.sh"

# The THIRD_PARTY_NOTICES.md sections and the licenses/boink/ texts of the platform bundle.
BOINK_TOOL_NOTICES='"Zig standard library and compiler_rt" musl "LLVM compiler-rt" mingw-w64'
BOINK_TOOL_LICENSES="README.md zig-LICENSE musl-COPYRIGHT llvm-LICENSE.TXT mingw-w64-COPYING"

# release_boink_tool VERSION BASE [TARGETS]: stage and bundle roc-boink-tool, then the app boink, whose
# main.roc names the platform's release URL (BASE/<file>). Adds both rows to $new (boink_tool_rows).
release_boink_tool() {
  local version=$1 base=${2%/} pf app t targets want nightly
  mkdir -p "$stage/roc-boink-tool"
  cp platforms/boink-tool/main.roc "$stage/roc-boink-tool/"
  targets=$(sed -n '/^\ttargets: {/,/^\t}/s/^\t\t\([a-z0-9]*\): {$/\1/p' platforms/boink-tool/main.roc)
  [ -n "$targets" ] || die "platforms/boink-tool/main.roc names no target"
  want=${3:-$targets}
  [ "$(printf '%s\n' $want | LC_ALL=C sort -u)" = "$(printf '%s\n' $targets | LC_ALL=C sort -u)" ] \
    || die "the targets ($(echo $want)) are not the targets of platforms/boink-tool/main.roc ($(echo $targets))"
  for t in $targets; do
    [ -f "platforms/boink-tool/targets/$t/libhost.a" ] || die "platforms/boink-tool/targets/$t/libhost.a is missing: run tools/zig/zig build boink-tool-host-$t"
    mkdir -p "$stage/roc-boink-tool/targets/$t"
    cp "platforms/boink-tool/targets/$t/libhost.a" "$stage/roc-boink-tool/targets/$t/"
    # x64win: the import libraries that roc's lld-link /nodefaultlib needs, from the pinned Zig.
    [ "$t" != x64win ] || scripts/boink-tool-win-libs.sh "$stage/roc-boink-tool/targets/$t" >&2
    # No debug info, no build path in a member name, deterministic archives (RB1).
    chmod -R u+w "$stage/roc-boink-tool/targets/$t"
    python3 -I scripts/release-normalize.py "$stage/roc-boink-tool/targets/$t" || die "the link inputs of $t were not normalized"
  done
  # The host is boink with no C library: the notices of the boink archives (release-tools.sh),
  # and mingw-w64 for the Windows import libraries (zig/boink/licenses/README.md).
  eval "notices \"\$stage/roc-boink-tool\" --only $BOINK_TOOL_NOTICES"
  mkdir -p "$stage/roc-boink-tool/licenses/boink"
  for f in $BOINK_TOOL_LICENSES; do cp "zig/boink/licenses/$f" "$stage/roc-boink-tool/licenses/boink/"; done
  pf=$(bundle roc-boink-tool)
  fetch "$home" "$stage" "$pf" platform || die "cannot fetch $pf from the local server"

  nightly=$(sed -n 's/^\t\troc: "\(nightly-[^"]*\)",$/\1/p' platforms/boink-tool/main.roc)
  [ -n "$nightly" ] || die "platforms/boink-tool/main.roc has no roc: pin"
  mkdir -p "$stage/boink"
  cp platforms/boink-tool/app/main.roc "$stage/boink/"
  cp LICENSE "$stage/boink/"
  replace "$stage/boink/main.roc" 'app [main!] { pf: platform "../main.roc" }' \
    "app [main!] {
	pf: platform \"$base/$pf\",
	roc: \"$nightly\",
}"
  app=$(bundle boink)
  boink_tool_rows "$new" "$version" "$base" "$pf" "$app"
  echo "$pf $app"
}

# boink_tool_rows DIR VERSION BASE PF APP: the rows of the two bundles in DIR/manifest.json
# (made when it is not there): roc-boink-tool with kind "platform" and boink with kind "app",
# each kind from the first word of the staged main.roc. urls.txt gets the platform only: it
# lists what an app header names, and no header names the app (fetch_all skips the kind app).
# Old rows of the two names are replaced, and their old files removed.
boink_tool_rows() {
  local dir=$1 version=$2 base=$3 commit nightly
  commit=$(git rev-parse HEAD 2>/dev/null) || commit=unknown
  if [ "$commit" != unknown ]; then
    declare -F release_guard >/dev/null || die "release_guard is not defined (release-lib.sh not sourced): the dirty check did not run"
    commit+=$(release_guard) || die "the tree is dirty"
  fi
  nightly=$("$roc" version) || die "$roc version failed"
  [[ $nightly =~ nightly-[0-9a-z-]+ ]] || die "$roc version names no nightly: $nightly"
  nightly=${BASH_REMATCH[0]}
  python3 -I - "$dir" "$version" "$commit" "${GITHUB_RUN_ID:-}" "$nightly" "$base" "$stage" "$4" "$5" <<'PY' || die "the rows of the boink tool bundles were not written"
import hashlib, json, os, re, sys
dir, version, commit, run, roc, base, stage, pf, app = sys.argv[1:]
want = {"roc-boink-tool": (pf, "platform"), "boink": (app, "app")}
path = os.path.join(dir, "manifest.json")
man = json.load(open(path)) if os.path.exists(path) else {"version": version, "commit": commit, "run": run, "roc": roc, "base_url": base, "files": []}
for old in [f for f in man["files"] if f["name"] in want and f["file"] != want[f["name"]][0]]:
    if os.path.exists(os.path.join(dir, old["file"])):
        os.remove(os.path.join(dir, old["file"]))
man["files"] = [f for f in man["files"] if f["name"] not in want]
for name, (file, kind) in want.items():
    head = re.sub(r"(?m)^\s*#.*\n", "", open(os.path.join(stage, name, "main.roc")).read()).split(None, 1)[0]
    if head != kind:
        sys.exit(f"{name}: main.roc starts with {head!r}, not {kind}")
    data = open(os.path.join(dir, file), "rb").read()
    man["files"].append({"name": name, "kind": kind, "hash": file[len(name) + 1:-len(".tar.zst")], "file": file,
                         "url": f"{base}/{file}", "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
with open(path, "w") as f:
    json.dump(man, f, indent=2)
    f.write("\n")
urls = os.path.join(dir, "urls.txt")
lines = [l for l in open(urls).read().splitlines() if l.split()[0] not in want] if os.path.exists(urls) else []
lines.append(f"roc-boink-tool {base}/{pf}")
open(urls, "w").write("\n".join(lines) + "\n")
PY
}

# boink-tool_steps: the builds of the hosts (scripts/release-platforms.sh steps/build).
boink-tool_steps() { echo "tools/zig/zig build boink-tool-host"; }

# boink_tool_check OUT VERSION WORK: the two bundles of OUT as Talon installs them. Fails with a
# message on the first problem. Uses the caller's `roc` and `die`; WORK is emptied.
#
# | # | Check                                                                                  |
# |---|----------------------------------------------------------------------------------------|
# | 1 | OUT has exactly one roc-boink-tool-<hash>.tar.zst and one boink-<hash>.tar.zst          |
# | 2 | The platform bundle has targets/<target>/libhost.a for each target of its main.roc, LICENSE, licenses/boink/ (BOINK_TOOL_LICENSES) and the THIRD_PARTY_NOTICES.md sections of BOINK_TOOL_NOTICES |
# | 3 | The app's main.roc starts with `app`, has a `roc:` pin and names the platform bundle   |
# | 4 | Through tests/release/talon_fake_api.py on 127.0.0.1, with a scratch home: `tln tool install Karakatiza666/roc-boink/boink@VERSION --yes` passes, and the installed `boink --version` prints `boink VERSION` |
#
# Before 4, the compiler of the pin (a hard link of roc), the app bundle (extracted) and the
# platform bundle (roc deps from the server's download route) go into the scratch caches, as Talon's tests do (Talon
# TESTING.md TQ2): Talon reads the release through the fake API, but the asset URLs are
# github.com URLs, which it does not reach before the release is published. TLN names tln
# (default: tln on PATH). The check fails first when `$TLN --version` is older than 0.0.5
# (older Talon gives roc \\?\ cache paths on Windows).
boink_tool_check() {
  local out=$1 version=$2 work=$3 pf app pfs apps t targets nightly api port tln rc=0 got nt
  tln=${TLN:-$(command -v tln)} || die "no tln: install Talon, or set TLN"
  got=$("$tln" --version 2>&1 | head -1) || true
  nt='\\?\'
  talon_version_ok "$got" 0.0.5 || die "check: tln (${got:-no version}) is older than 0.0.5 (it gives roc $nt cache paths on Windows); set TLN to a tln 0.0.5 or later"
  pfs=$(cd "$out" && ls roc-boink-tool-*.tar.zst 2>/dev/null)
  apps=$(cd "$out" && ls boink-*.tar.zst 2>/dev/null)
  [ "$(printf '%s' "$pfs" | grep -c .)" = 1 ] || die "check: $out has $(printf '%s' "$pfs" | grep -c .) roc-boink-tool bundles, not 1"
  [ "$(printf '%s' "$apps" | grep -c .)" = 1 ] || die "check: $out has $(printf '%s' "$apps" | grep -c .) boink app bundles, not 1"
  pf=$pfs app=$apps
  rm -rf "$work"
  mkdir -p "$work/pf" "$work/app"
  tar --zstd -xf "$out/$pf" -C "$work/pf" || die "check: cannot extract $pf"
  tar --zstd -xf "$out/$app" -C "$work/app" || die "check: cannot extract $app"
  targets=$(sed -n '/^\ttargets: {/,/^\t}/s/^\t\t\([a-z0-9]*\): {$/\1/p' "$work/pf/main.roc")
  [ -n "$targets" ] || die "check: $pf names no target"
  for t in $targets; do
    [ -s "$work/pf/targets/$t/libhost.a" ] || die "check: $pf has no targets/$t/libhost.a for its target $t"
  done
  [ -s "$work/pf/LICENSE" ] || die "check: $pf has no LICENSE"
  for f in $BOINK_TOOL_LICENSES; do
    [ -s "$work/pf/licenses/boink/$f" ] || die "check: $pf has no licenses/boink/$f"
  done
  eval "set -- $BOINK_TOOL_NOTICES"
  for f; do
    grep -q "^## $f" "$work/pf/THIRD_PARTY_NOTICES.md" 2>/dev/null || die "check: the THIRD_PARTY_NOTICES.md of $pf has no section $f"
  done
  [ "$(grep -v '^\s*#' "$work/app/main.roc" | awk 'NF {print $1; exit}')" = app ] || die "check: the main.roc of $app does not start with app"
  nightly=$(sed -n 's/^\troc: "\(nightly-[^"]*\)",$/\1/p' "$work/app/main.roc")
  [ -n "$nightly" ] || die "check: the main.roc of $app has no roc: pin"
  grep -q "platform \"[^\"]*/$pf\"" "$work/app/main.roc" || die "check: the main.roc of $app does not name $pf"

  mkdir -p "$work/home" "$work/cache/roc/toolchains/$nightly" "$work/build" "$work/tmp" "$work/fetch"
  # The app bundle as Talon unpacks it: packages/<hash>/.
  t=${app#boink-}
  mkdir -p "$work/cache/roc/packages/${t%.tar.zst}"
  tar --zstd -xf "$out/$app" -C "$work/cache/roc/packages/${t%.tar.zst}" || die "check: cannot extract $app"
  ln "$roc" "$work/cache/roc/toolchains/$nightly/roc" 2>/dev/null || cp "$roc" "$work/cache/roc/toolchains/$nightly/roc"
  printf '{"format":1,"id":"%s","compat":null}\n' "$nightly" >"$work/cache/roc/toolchains/$nightly/.talon.json"
  python3 -I tests/release/talon_fake_api.py "$out" "$version" --port-file "$work/port" --deadline 590 2>"$work/api.log" &
  api=$!
  timeout 20 bash -c 'until [ -f "$1" ]; do sleep 0.1; done' _ "$work/port" || { kill "$api"; die "check: the fake API did not start"; }
  port=$(cat "$work/port")
  printf 'app [] {\n\tpf: platform "http://127.0.0.1:%s/Karakatiza666/roc-boink/releases/download/%s/%s",\n}\n' "$port" "$version" "$pf" >"$work/fetch/main.roc"
  (
    export HOME=$work/home XDG_CACHE_HOME=$work/cache ROC_CACHE_DIR=$work/build XDG_DATA_HOME=$work/home/.local/share \
      XDG_CONFIG_HOME=$work/home/.config TMPDIR=$work/tmp CI=true TALON_REGISTRY=direct TALON_GITHUB_API=http://127.0.0.1:$port
    timeout 300 "$roc" deps "$work/fetch/main.roc" >"$work/deps.log" 2>&1 || { cat "$work/deps.log" >&2; echo "check: roc deps of $pf failed" >&2; exit 1; }
    timeout 500 "$tln" tool install "Karakatiza666/roc-boink/boink@$version" --yes >"$work/install.log" 2>&1 \
      || { cat "$work/install.log" >&2; echo "check: tln tool install Karakatiza666/roc-boink/boink@$version failed" >&2; exit 1; }
    got=$(timeout 30 "$work/home/.local/bin/boink" --version) || { echo "check: the installed boink --version failed" >&2; exit 1; }
    [ "$got" = "boink $version" ] || { echo "check: the installed boink --version printed '$got', not 'boink $version'" >&2; exit 1; }
  ) || rc=1
  kill "$api" 2>/dev/null || true
  wait "$api" 2>/dev/null || true
  [ $rc = 0 ] || die "check: the install through Talon failed (the API log: $work/api.log)"
  echo "[release-boink-tool] check: $pf ($(echo $targets)) and $app install with Talon; boink --version is boink $version" >&2
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  . "$(dirname "$0")/roc-env.sh"
  set -euo pipefail
  shopt -s inherit_errexit 2>/dev/null || true  # bash 3.2 (macOS /bin/bash) has no inherit_errexit
  cd "$(dirname "$0")/.."
  root=$(pwd)
  if [ "${1:-}" = check ]; then
    [ $# -eq 3 ] || { echo "usage: scripts/release-boink-tool.sh check OUT_DIR VERSION" >&2; exit 2; }
    roc=$(cd tools/roc && pwd)/roc
    export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
    mkdir -p "$TMPDIR"
    . scripts/release-lib.sh
    die() { echo "release-boink-tool.sh: $*" >&2; exit 1; }
    # Early: a dirty tree fails in seconds (checked again before the rows).
    declare -F release_guard >/dev/null || die "release_guard is not defined (release-lib.sh not sourced): the dirty check did not run"
    [ "$(git rev-parse HEAD 2>/dev/null || echo unknown)" = unknown ] || release_guard >/dev/null || die "the tree is dirty"
    boink_tool_check "$(cd "$2" && pwd)" "$3" "$root/.tmp/boink-tool-check"
    exit 0
  fi
  version=${1:-$(scripts/zon-version.sh)}
  base=${2:-https://github.com/Karakatiza666/roc-boink/releases/download/$version}
  base=${base%/}
  out=${3:-dist/$version}
  targets=${4:-}
  roc=${ROC:-tools/roc/roc}
  roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
  export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
  mkdir -p "$TMPDIR" .tmp/release
  . scripts/release-lib.sh
  die() { echo "release-boink-tool.sh: $*" >&2; exit 1; }
  # Early: a dirty tree fails in seconds (checked again before the rows).
  declare -F release_guard >/dev/null || die "release_guard is not defined (release-lib.sh not sourced): the dirty check did not run"
  [ "$(git rev-parse HEAD 2>/dev/null || echo unknown)" = unknown ] || release_guard >/dev/null || die "the tree is dirty"
  [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $version is not MAJOR.MINOR.PATCH"
  stage=$(mktemp -d "$root/.tmp/release/boink-tool-$version.XXXXXX")
  serve_pid=
  trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2>/dev/null || true; rm -rf "$stage"' EXIT
  trap 'exit 143' TERM
  new="$stage/out"
  home="$stage/home"
  mkdir -p "$new" "$out"
  new_home "$home"
  serve_dir "$new" "$stage"
  # The rows go to the bundles' directory first, then the bundles and the rows into out.
  for f in urls.txt manifest.json; do [ ! -f "$out/$f" ] || cp "$out/$f" "$new/"; done
  release_boink_tool "$version" "$base" "$targets" >"$stage/names"
  for f in "$new"/*; do cp "$f" "$out/"; done
  echo "The boink tool bundles of $version in $out:" >&2
  cat "$stage/names"
fi
