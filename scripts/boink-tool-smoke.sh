#!/usr/bin/env bash
# The smoke test of boink as a Talon tool (TL1), on the machine it runs on: Linux (x64musl,
# arm64musl) or Windows x64 in Git Bash (x64win). The workflow boink-tool-targets runs it on
# ubuntu-24.04-arm and windows-latest; a local run on Linux x64 is its dry run.
#
#   scripts/boink-tool-smoke.sh DIST VERSION ARCHIVED_BOINK WORK [TLN]
#
# DIST holds the bundles of scripts/release-boink-tool.sh (roc-boink-tool-<hash>.tar.zst and
# boink-<hash>.tar.zst) for VERSION. ARCHIVED_BOINK is the boink of scripts/release-tools.sh for
# the same machine, or - for no comparison. WORK is a new scratch directory. ROC names the compiler (default
# tools/roc/roc, or roc.exe). TLN, when given, is a Talon 0.0.4 binary.
#
# | Step | What                                                                          |
# |------|-------------------------------------------------------------------------------|
# | 1    | tests/release/talon_fake_api.py serves DIST on 127.0.0.1 (TALON_GITHUB_API)    |
# | 2    | `roc build --opt=speed` of the app bundle, the platform from the loopback URL  |
# | 3    | `boink --version` prints `boink <.version of build.zig.zon>`                  |
# | 4    | `boink check` of a copy of examples/todomvc_tpl exits 0; with ARCHIVED_BOINK, |
# |      | its `check`, `gen` and `emit` too, and the generated files are byte-identical |
# | 5    | with TLN: `tln tool install <repo>/boink@VERSION --yes`, then the installed    |
# |      | boink's `--version` is the same text. On Windows only with TALON_WINDOWS=true  |
#
# Every wait has a deadline. The fake API binds 127.0.0.1 only and stops at the end.
set -uo pipefail
[ $# -ge 4 ] || { echo "usage: $0 DIST VERSION ARCHIVED_BOINK WORK [TLN]" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
dist=$(cd "$1" && pwd); version=$2; archived=$3; work=$4; tln=${5:-}
repo=Karakatiza666/roc-boink
exe=; win=; case "$(uname -s)" in MINGW* | MSYS* | CYGWIN*) exe=.exe; win=1 ;; esac
roc=${ROC:-$root/tools/roc/roc$exe}
# A path for a native program: Windows form under Git Bash.
nat() { if [ -n "$win" ]; then cygpath -w "$1"; else echo "$1"; fi; }
fail=0
bad() { echo "FAIL: $*"; fail=1; }

rm -rf "${work:?}"; mkdir -p "$work/tmp" "$work/home" "$work/cache"
work=$(cd "$work" && pwd)
export TMPDIR=$work/tmp
pf=$(cd "$dist" && ls roc-boink-tool-*.tar.zst)
app=$(cd "$dist" && ls boink-*.tar.zst)
[ "$(echo "$app" | wc -w)" = 1 ] || { echo "FAIL: DIST has not exactly one boink-*.tar.zst"; exit 1; }

echo "== 1. fake API"
python3 -I "$root/tests/release/talon_fake_api.py" "$dist" "$version" --port-file "$work/port" --deadline 580 2>"$work/api.log" &
api=$!
trap 'kill "$api" 2>/dev/null' EXIT
timeout 20 bash -c "until [ -s '$work/port' ]; do sleep 0.1; done" || { echo "FAIL: the fake API gave no port"; cat "$work/api.log"; exit 1; }
port=$(cat "$work/port")
loop=http://127.0.0.1:$port/$repo/releases/download/$version

echo "== 2. roc build --opt=speed of $app"
mkdir -p "$work/app"
zstd -dc "$dist/$app" | tar -x -C "$work/app" || { echo "FAIL: cannot extract $app"; exit 1; }
url=$(sed -n 's/^\tpf: platform "\(.*\)",$/\1/p' "$work/app/main.roc")
[ -n "$url" ] || { echo "FAIL: $app main.roc names no platform URL"; exit 1; }
echo "platform $url, served as $loop/$pf"
tool=$work/boink$exe
(cd "$work/app" && XDG_CACHE_HOME=$(nat "$work/cache") timeout 500 "$roc" build --opt=speed \
  --output="$(nat "$tool")" --replace-dep "$url" "$loop/$pf" main.roc) || bad "roc build of the app"
[ -f "$tool" ] || { echo "FAIL: no $tool"; exit 1; }
file "$tool" 2>/dev/null || true
echo "$tool: $(wc -c <"$tool") B"

want="boink $(sed -n 's/^ *\.version = "\(.*\)",$/\1/p' "$root/build.zig.zon")"
echo "== 3. boink --version (want: $want)"
got=$(timeout 60 "$tool" --version | tr -d '\r'); echo "$got"
[ "$got" = "$want" ] || bad "boink --version printed '$got', not '$want'"

echo "== 4. boink check, gen, emit: the tool and the archived boink"
kinds=tool; [ "$archived" = - ] || kinds="tool archived"
for k in $kinds; do
  b=$tool; [ $k = tool ] || b=$archived
  a=$work/cmp/$k/todomvc_tpl; mkdir -p "$work/cmp/$k/home"
  cp -r "$root/examples/todomvc_tpl" "$a"; rm -rf "$a/.boink"
  up=$(realpath --relative-to="$a" "$root"); sed -i "s|\"\.\./\.\./|\"$up/|" "$a/app.roc"
  h=$(nat "$work/cmp/$k/home")
  (cd "$a" && HOME=$h USERPROFILE=$h XDG_CACHE_HOME=$h timeout 300 "$b" check --roc="$(nat "$roc")" app.roc 2>&1 | tail -3
    [ "${PIPESTATUS[0]}" = 0 ] || echo "FAIL: $k boink check")
  (cd "$a" && HOME=$h timeout 120 "$b" gen . 2>&1 | tail -3; [ "${PIPESTATUS[0]}" = 0 ] || echo "FAIL: $k boink gen")
  (cd "$a" && HOME=$h timeout 120 "$b" emit TodoMvc.boink >"$work/cmp/$k.emit" 2>&1 || echo "FAIL: $k boink emit")
done 2>&1 | tee "$work/cmp.log"
grep -q '^FAIL' "$work/cmp.log" && fail=1
if [ "$archived" != - ]; then
  diff -r "$work/cmp/tool/todomvc_tpl" "$work/cmp/archived/todomvc_tpl" && echo "generated files IDENTICAL" || bad "the generated files differ"
  cmp "$work/cmp/tool.emit" "$work/cmp/archived.emit" && echo "emit IDENTICAL ($(wc -c <"$work/cmp/tool.emit") B)" || bad "emit differs"
fi

# skip: tln tool install on Windows needs a Talon release after v0.0.4 (v0.0.4 passes \\?\ cache paths, and roc then misses targets/; reported 2026-12-10). Set the input talon_windows=true to test a newer Talon.
if [ -n "$tln" ] && [ -n "$win" ] && [ "${TALON_WINDOWS:-false}" != true ]; then
  echo '== 5. skip: tln tool install on Windows needs a Talon release after v0.0.4 (v0.0.4 passes \\?\ cache paths, and roc then misses targets/; reported 2026-12-10). Set the input talon_windows=true to test a newer Talon.'
  tln=
fi
if [ -n "$tln" ]; then
  echo "== 5. tln tool install $repo/boink@$version"
  t=$work/talon; mkdir -p "$t/home" "$t/cache" "$t/appdata" "$t/tmp"
  # The compiler of the pin, as Talon installs it (toolchains/<id>/roc and .talon.json).
  n=$(cat "$root/.roc-version"); mkdir -p "$t/cache/roc/toolchains/$n"
  cp "$roc" "$t/cache/roc/toolchains/$n/roc$exe"
  printf '{"format":1,"id":"%s","compat":null}\n' "$n" >"$t/cache/roc/toolchains/$n/.talon.json"
  # The platform into the package cache from the loopback URL; the app bundle by its hash.
  printf 'app [] {\n\tpf: platform "%s",\n}\n' "$loop/$pf" >"$t/fetch.roc"
  XDG_CACHE_HOME=$(nat "$t/cache") timeout 120 "$roc" deps "$(nat "$t/fetch.roc")" || bad "roc deps of $pf"
  h=${app#boink-}; h=${h%.tar.zst}; mkdir -p "$t/cache/roc/packages/$h"
  zstd -dc "$dist/$app" | tar -x -C "$t/cache/roc/packages/$h"
  (export HOME=$(nat "$t/home") USERPROFILE=$(nat "$t/home") XDG_CACHE_HOME=$(nat "$t/cache") \
     LOCALAPPDATA=$(nat "$t/cache") APPDATA=$(nat "$t/appdata") XDG_DATA_HOME=$(nat "$t/home/.local/share") \
     XDG_CONFIG_HOME=$(nat "$t/home/.config") TMPDIR=$t/tmp CI=true TALON_REGISTRY=direct \
     TALON_GITHUB_API=http://127.0.0.1:$port
   timeout 500 "$tln" tool install "$repo/boink@$version" --yes; echo "exit $?") | tee "$t/install.log"
  grep -qx 'exit 0' "$t/install.log" || bad "tln tool install"
  b=$(ls "$t/home/.local/bin/boink$exe" "$t/cache/talon/bin/boink$exe" "$t/home/.local/share/talon/bin/boink$exe" 2>/dev/null | head -1)
  if [ -n "$b" ]; then
    echo "installed: $b"; file "$b" 2>/dev/null || true
    got=$(timeout 60 "$b" --version | tr -d '\r'); echo "$got"
    [ "$got" = "$want" ] || bad "the installed boink --version printed '$got', not '$want'"
  else
    bad "no installed boink$exe"; find "$t" -maxdepth 5 -name "boink*" 2>/dev/null
  fi
fi

echo "== fake API log"; cat "$work/api.log"
[ $fail = 0 ] && echo "PASS boink-tool-smoke" || echo "FAIL boink-tool-smoke"
exit $fail
