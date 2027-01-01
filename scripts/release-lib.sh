# Functions that scripts/release.sh and scripts/release-apps.sh share (sourced from the repo
# root, not run): the bundle helpers of release.sh, a local server of a release directory, a
# home with a Roc cache of its own, and the check of a platform bundle. The caller sets `roc`
# (an absolute path).

# release_dirty [ROOT]: print the paths that make the tree of ROOT dirty for a release (one
# `git status --porcelain` line each); print nothing for a clean tree. ROOT defaults to the
# repository of this file, never the current directory. Dirty is a tracked change, or an
# untracked file under the source dirs of a release (editors: the .vsix): the runner's logs and
# caches (the checkout root, .tmp/) are not sources. Fails when git does.
release_dirty() {
  local root=${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)} tracked sources
  tracked=$(git -C "$root" status --porcelain --untracked-files=no) || return 1
  sources=$(git -C "$root" status --porcelain -- packages programs platforms hostlib zig licenses scripts templates examples editors) || return 1
  printf '%s\n' "$tracked" "$sources" | sed '/^$/d' | awk '!seen[$0]++'
}

# release_guard [ROOT]: the one rule of a release for a dirty tree, for every release script.
# Clean: prints nothing, returns 0. Dirty: prints the first paths and the rule to stderr and
# returns 1, except with RELEASE_ALLOW_DIRTY=1 (a local experiment, never a published release):
# a warning, `-dirty` on stdout (the caller appends it to the commit) and 0. The caller skips it
# when the commit is unknown (no git).
release_guard() {
  local changes
  changes=$(release_dirty "$@") || { echo "release: git status failed" >&2; return 1; }
  [ -n "$changes" ] || return 0
  if [ "${RELEASE_ALLOW_DIRTY:-}" = 1 ]; then
    echo "release: WARNING: dirty tree, RELEASE_ALLOW_DIRTY=1 (a local experiment, never a published release)" >&2
    printf %s -dirty
    return 0
  fi
  echo "release: the tree is dirty; the first paths:" >&2
  printf '%s\n' "$changes" | head -n 5 >&2
  echo "release: a release needs a clean tree (RELEASE_ALLOW_DIRTY=1 for a local experiment)" >&2
  return 1
}

# dist_rustflags ROOT: CARGO_ENCODED_RUSTFLAGS of a release's Rust hosts, built from the
# checkout ROOT: no path of the build machine is in them.
dist_rustflags() {
  printf '%s' "--remap-path-prefix=$1=/boink --remap-path-prefix=$HOME/.cargo=/cargo --remap-path-prefix=$HOME/.rustup=/rustup" | tr ' ' '\037'
}

# zig_prefetch [ZIG_BUILD_OPTION...]: fetch the dependencies that a zig build with these options
# needs (DVUI, SDL and their lazy ones, from archive URLs) before the build, so that one failed
# download (HttpConnectionClosing, TlsInitializationFailed) does not fail the build. Three tries,
# ZIG_FETCH_SLEEP seconds (10) between them, each a capped medium job (scripts/job.sh), logging
# "[fetch] try N of 3: ok|failed (rc)". The command is `zig build -l OPTION...` (list the steps:
# zig runs build.zig and fetches the lazy dependencies that the steps being built ask for, as a
# build does, and compiles nothing). Not `--fetch` and not `--fetch=all`: those resolve every lazy
# dependency of the options, which pulls in dvui's pugl -> cairo_zig -> freetype-2.14.3 chain
# (a tarball of savannah, a flaky mirror) that no build of ours uses, and `all` fails always on
# SDL's pulseaudio_windows (its hash does not hold on Linux). ZIG_FETCH_CMD replaces the command
# (tests/release/fetch_retry_test.sh), ZIG_FETCH_JOB the job wrapper (empty: none). With -Ddvui,
# scripts/zig-seed.sh runs first. Run from the repository root. Fails after the third failed try.
# A "429 Too Many Requests" (gitlab.freedesktop.org limits its archives; Zig shows no Retry-After):
# four tries, waits of ZIG_FETCH_429_WAITS (30 90 180 s), before each retry
# `scripts/zig-seed.sh 429 LOG` (the same GitLab tags by git, one at a time), and the retries have
# -j1, so Zig downloads one package at a time and not all at once.
zig_prefetch() {
  local n=1 max=3 rc wait jobs= log
  local -a job waits
  read -r -a job <<< "${ZIG_FETCH_JOB-scripts/job.sh medium --timeout 600 ${ZIG_FETCH_PEAK:+--peak} --}"
  read -r -a waits <<< "${ZIG_FETCH_429_WAITS:-30 90 180}"
  case " $* " in *" -Ddvui "*) [ -n "${ZIG_FETCH_CMD:-}" ] || scripts/zig-seed.sh ;; esac
  log=$(mktemp) || return 1
  while :; do
    # The group keeps `set -e` of a caller from ending the shell at a failed try.
    # shellcheck disable=SC2086
    { "${job[@]}" ${ZIG_FETCH_CMD:-tools/zig/zig build -l} "$@" $jobs 2>&1 > /dev/null && echo 0 > "$log.rc" || echo $? > "$log.rc"; } | tee "$log" >&2
    rc=$(cat "$log.rc")
    if [ "$rc" -eq 0 ]; then
      echo "[fetch] try $n of $max: ok" >&2
      break
    fi
    ! grep -q "bad HTTP response code: '429" "$log" || { max=$((${#waits[@]} + 1)); jobs=-j1; }
    echo "[fetch] try $n of $max: failed ($rc)" >&2
    [ "$n" -lt "$max" ] || break
    wait=${ZIG_FETCH_SLEEP:-10}
    if [ -n "$jobs" ]; then
      wait=${waits[n - 1]}
      echo "[fetch] 429: waiting $wait s, then one download at a time" >&2
    fi
    sleep "$wait"
    [ -z "$jobs" ] || scripts/zig-seed.sh 429 "$log"
    n=$((n + 1))
  done
  rm -f "$log" "$log.rc"
  return $((rc != 0))
}

# serve_dir DIR WORK: serve DIR on 127.0.0.1 at a free port (the server binds port 0, so no
# other run can take the port between the choice and the bind). Sets serve_port and serve_pid;
# the caller stops serve_pid in its EXIT trap. WORK keeps the port file and the log.
serve_dir() {
  rm -f "$2/port"
  python3 -I -c '
import functools, http.server, os, sys
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1])
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
with open(sys.argv[2] + ".new", "w") as f:
    f.write(str(server.server_port))
os.rename(sys.argv[2] + ".new", sys.argv[2])
server.serve_forever()
' "$1" "$2/port" >"$2/server.log" 2>&1 &
  serve_pid=$!
  for _ in $(seq 100); do
    [ -f "$2/port" ] && { serve_port=$(cat "$2/port"); return 0; }
    kill -0 "$serve_pid" 2>/dev/null || break
    sleep 0.1
  done
  cat "$2/server.log" >&2
  echo "the local server of $1 did not start" >&2
  return 1
}

# The URL of roc-msgpack that core names (run from the repo root). Each app header has it as a
# `# msgpack:` comment: an app that imports MsgPack itself names the same URL.
msgpack_url() { sed -n 's/^[[:space:]]*msgpack: "\(https:[^"]*\)",$/\1/p' packages/core/main.roc; }

# header_msgpack HEADER: fails when HEADER has no `# msgpack:` line with that URL.
header_msgpack() {
  local url
  url=$(msgpack_url)
  [ -n "$url" ] && grep -qxF "# msgpack: \"$url\"" "$1" && return 0
  echo "$1 has no '# msgpack:' line with the URL of packages/core/main.roc" >&2
  return 1
}

# new_home DIR: an empty home and Roc cache. The packages of other projects (roc-websocket,
# basic-webserver, http, roc-msgpack) are copied from the user's package cache when they are there. Roc
# downloads those that are not, and all of them with RELEASE_NO_SEED=1. Nothing of Boink is
# copied.
new_home() {
  local from=${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages to=$1/.cache/roc/packages url hash
  rm -rf "$1"
  mkdir -p "$to"
  [ "${RELEASE_NO_SEED:-}" != 1 ] || return 0
  for url in $(grep -ho 'https://[^" ]*\.tar\.zst' platforms/web/main.roc packages/core/main.roc examples/ssr/server.roc programs/rocl/main.roc plugins/markdown/main.roc); do
    hash=${url##*/}
    hash=${hash%.tar.zst}
    if [ -d "$from/$hash" ] && [ -f "$from/$hash.deps" ]; then
      # -L: in the keyed cache of roc-env.sh a package is a link.
      cp -RL "$from/$hash" "$from/$hash.deps" "$to/"
    fi
  done
}

# roc_again ARG...: `$roc` with these arguments (`check` or `build` first). After a crash of the compiler it
# runs again: with no cache, then also with one job, because the jobs of one run can race
# (roc-lang/roc#14541). An error that roc reports never runs again. stdout has the output of the last
# run, and each crash goes to the stderr of the script (7), because the callers keep that of roc.
roc_again() {
  local out code more
  for more in '' --no-cache '--no-cache --jobs=1'; do
    code=0
    # shellcheck disable=SC2086
    out=$("$roc" "$1" $more "${@:2}" 2>&1) || code=$?
    roc_crashed "$code" "$out" || break
    printf '%s\n' "$out" "roc $1 ${more:-with its defaults}: the Roc compiler crashed (exit $code)" >&7
  done
  printf '%s\n' "$out"
  return "$code"
}
exec 7>&2

# roc_crashed CODE OUTPUT: whether a signal of a fault ended roc, or its handler of crashes wrote so.
# A run that a limit of time or memory stopped (124, 137, 143) is no crash.
roc_crashed() {
  case $1 in 132 | 133 | 134 | 135 | 136 | 138 | 139) return 0 ;; esac
  case $2 in *'in the Roc compiler'*) return 0 ;; esac
  return 1
}

# roc_in HOME ARG...: roc with that home and its Roc cache; `check` and `build` with roc_again.
roc_in() {
  local home=$1 run=("$roc")
  shift
  case ${1:-} in check | build) run=(roc_again) ;; esac
  HOME="$home" XDG_CACHE_HOME="$home/.cache" "${run[@]}" "$@"
}

# fetch HOME WORK FILE package|platform: download the bundle FILE of the served directory into
# the Roc cache of HOME. Roc keeps a download by its content hash, so an app that names the
# bundle's release URL (with no such file uploaded yet) finds it there. 127.0.0.1, where the server
# listens: roc sends a `localhost` URL to the first loopback address of getaddrinfo, ::1 on some Macs.
fetch() {
  local dir=$2/fetch url="http://127.0.0.1:$serve_port/$3" hash log
  hash=${3##*-}
  hash=${hash%.tar.zst}
  rm -rf "$dir"
  mkdir -p "$dir"
  if [ "$4" = platform ]; then
    printf 'app [] {\n\tpf: platform "%s",\n}\n' "$url" >"$dir/main.roc"
  else
    printf 'package [] {\n\tdep: "%s",\n}\n' "$url" >"$dir/main.roc"
  fi
  if ! log=$(roc_in "$1" deps "$dir/main.roc" 2>&1) || [ ! -d "$1/.cache/roc/packages/$hash" ]; then
    printf '%s\n' "$log" >&2
    echo "cannot fetch $3 from the local server, whose log is:" >&2
    sed 's/^/  /' "$2/server.log" >&2
    return 1
  fi
}

# The rows of urls.txt that are no bundle of a release: the packages of the server of
# `boink new --ssr` (zig/boink/src/new.zig `third_party`). No check serves or fetches them.
THIRD_PARTY="basic-webserver http"

# fetch_all HOME WORK DIST: every bundle of DIST/urls.txt, in its order (core first), as the
# kind that DIST/manifest.json gives it. Roc has a smaller size limit for a package than for a
# platform, so a wrong kind can fail a large platform. An allow-list: only the kinds platform
# and package are fetched, and a row of any other kind (tool: a boink archive; app: the boink
# app bundle that Talon builds, scripts/release-boink-tool.sh; editor) is skipped, because no
# app header names it. A row of THIRD_PARTY is skipped too: Roc downloads it from its own
# release. Any other row with no kind fails.
fetch_all() {
  local name url kind
  while read -r name url; do
    [[ " $THIRD_PARTY " != *" $name "* ]] || continue
    kind=$(python3 -I -c '
import json, sys
kinds = [f.get("kind") for f in json.load(open(sys.argv[1]))["files"] if f["name"] == sys.argv[2]]
if len(kinds) != 1 or not kinds[0]:
    sys.exit(f"{sys.argv[1]}: no kind (platform or package) for {sys.argv[2]}")
print(kinds[0])
' "$3/manifest.json" "$name") || return 1
    case $kind in platform | package) ;; *) continue ;; esac
    fetch "$1" "$2" "${url##*/}" "$kind" || return 1
  done <"$3/urls.txt"
}

# check_platform HOME WORK DIST NAME APP: the platform bundle NAME of DIST as an app sees it.
# Serves DIST, makes HOME empty, fetches every bundle of DIST (fetch_all, so NAME as a
# platform), then `roc build` of APP, whose header names the release URL of NAME. The release
# URL need not be live: the bundles are in the Roc cache of HOME by their hashes. Stops the
# server before it returns. Fails with a message on an error.
check_platform() {
  local home=$1 work=$2 dist=$3 name=$4 app=$5 url log rc=0
  url=$(url_of "$name" "$dist") || { echo "check_platform: $dist/urls.txt has no $name" >&2; return 1; }
  grep -qF "platform \"$url\"" "$app" || { echo "check_platform: $app does not name $url" >&2; return 1; }
  mkdir -p "$work"
  serve_dir "$dist" "$work" || return 1
  new_home "$home"
  if ! fetch_all "$home" "$work" "$dist"; then
    rc=1
    echo "check_platform: cannot fetch the bundles of $dist" >&2
  elif ! log=$(cd "$(dirname "$app")" && roc_in "$home" build "$(basename "$app")" 2>&1); then
    rc=1
    printf '%s\n' "$log" >&2
    echo "check_platform: roc build of $app on $name failed" >&2
  fi
  kill "$serve_pid" 2>/dev/null || true
  wait "$serve_pid" 2>/dev/null || true
  serve_pid=
  return $rc
}

# plugin_copy DIR PF_URL API_URL: a copy of examples/plugin in DIR whose Build.roc and
# plugin name the release URLs of roc-boink-plugin and roc-boink-plugin-api, and whose app.roc
# names the repo's packages by paths from DIR (roc refuses an absolute path). Run from the repo root.
plugin_copy() {
  local app=$1 up
  rm -rf "$app"
  cp -r examples/plugin "$app"
  rm -rf "$app/.boink"
  up=$(realpath --relative-to="$app" "$(pwd)")
  sed -i "s|\"\.\./\.\./|\"$up/|" "$app/app.roc"
  replace "$app/Build.roc" 'platform "../../platforms/plugin/main.roc"' "platform \"$2\"" || return 1
  replace "$app/Build.roc" 'plugin: "../../packages/plugin/main.roc"' "plugin: \"$3\"" || return 1
  replace "$app/plugins/upper/main.roc" 'plugin: "../../../../packages/plugin/main.roc"' "plugin: \"$3\"" || return 1
  if grep -rn 'platforms/plugin\|packages/plugin' "$app" >&2; then
    echo "plugin_copy: $app still names the plugin platform or package by path" >&2
    return 1
  fi
}

# plugin_targets: one line `TARGET INPUT...` for each enabled row of the table of
# zig/boink/src/roc_target.zig: the files of targets/TARGET/ that roc links a plugin runner with.
# Run from the repo root.
plugin_targets() {
  python3 -I - zig/boink/src/roc_target.zig <<'PY'
import re, sys
rows = 0
for line in open(sys.argv[1]):
    m = re.match(r'\s*\.\{ \.name = "([a-z0-9]+)",.*\.enabled = true \},$', line)
    if m:
        inputs = re.search(r"\.inputs = &\.\{([^}]*)\}", line)
        print(m.group(1), *(re.findall(r'"([^"]+)"', inputs.group(1)) if inputs else ["libhost.a"]))
        rows += 1
if not rows:
    sys.exit(f"{sys.argv[1]}: no enabled row")
PY
}

# hosts_check NAME BUNDLE DIR: the platform BUNDLE (its main.roc in DIR, "" or "export/") names
# each target of plugin_targets and holds every input of it. Run from the repo root.
hosts_check() {
  local list files main t inputs f rc=0
  list=$(plugin_targets) && [ -n "$list" ] || { echo "$1: no target list" >&2; return 1; }
  files=$(tar --zstd -tvf "$2" | awk '$3 > 0 { print $NF }' | sed 's#^\./##') || { echo "$1: cannot read $2" >&2; return 1; }
  main=$(tar --zstd -xOf "$2" "$(tar --zstd -tf "$2" | grep -xE "(\./)?${3}main\.roc")") || { echo "$1: $2 has no ${3}main.roc" >&2; return 1; }
  while read -r t inputs; do
    grep -q "^		$t: {\$" <<<"$main" || { echo "$1: the ${3}main.roc of $2 has no target $t" >&2; rc=1; }
    for f in $inputs; do
      grep -qxF "${3}targets/$t/$f" <<<"$files" || { echo "$1: $2 has no ${3}targets/$t/$f" >&2; rc=1; }
    done
  done <<<"$list"
  return $rc
}

# plugin_bundle_check BUNDLE: hosts_check of the roc-boink-plugin bundle.
plugin_bundle_check() { hosts_check plugin_bundle_check "$1" ""; }

# export_bundle_check BUNDLE: hosts_check of the export platform of the roc-boink-web bundle.
export_bundle_check() { hosts_check export_bundle_check "$1" export/; }

# plugin_cross_check HOME APP: `roc build --target=T` of APP/Build.roc for each target of
# plugin_targets, with the bundles that the Roc cache of HOME holds (check_platform put them
# there), then the file format of each runner (scripts/plugin-cross.sh). Run from the repo root.
plugin_cross_check() {
  local home=$1 app=$2 list t inputs exe log rc=0 root
  root=$(pwd)
  list=$(plugin_targets) && [ -n "$list" ] || { echo "plugin_cross_check: no target list" >&2; return 1; }
  while read -r t inputs; do
    exe=runner
    [ "$t" != x64win ] || exe=runner.exe
    mkdir -p "$app/cross/$t"
    if ! log=$(cd "$app" && roc_in "$home" build --specialize=yes --opt=speed --target="$t" --output="cross/$t/$exe" Build.roc 2>&1 </dev/null); then
      printf '%s\n' "$log" >&2
      echo "plugin_cross_check: $t: roc build of $app/Build.roc failed" >&2
      rc=1
    elif ! bash "$root/scripts/plugin-cross.sh" --check "$t" "$app/cross/$t/$exe" </dev/null; then
      rc=1
    else
      echo "plugin_cross_check: $t ok"
    fi
  done <<<"$list"
  return $rc
}

# url_of NAME DIST: the release URL of a bundle.
url_of() { sed -n "s/^$1 //p" "$2/urls.txt" | grep .; }

# clean LOG: roc reported no error, and no warning outside a package that is not ours (roc
# exits 1 on an error but still writes the output, and 2 when it only warns, so the report
# decides).
# (A here-string: under pipefail `printf | grep -q` ends with 141 when grep closes the pipe first.)
clean() {
  local all upstream
  all=$(printf '%s\n' "$1" | grep -c '^── ● ')
  upstream=$(printf '%s\n' "$1" | grep -cE '^── ● .*roc/packages/[A-Za-z0-9]+/')
  [ "$all" -eq "$upstream" ] && ! grep -qE '^── ✗ |[1-9][0-9]* errors? and' <<<"$1"
}

# The functions below make the bundles of a release. They use the caller's `stage` (the work
# directory), `new` (the release directory), `home` (the home of `roc bundle`) and `die`.

# bundle NAME: bundle the staged directory NAME (main.roc first, then every other file in it)
# as NAME-<hash>.tar.zst and print that name. A file joins a bundle when it is copied there.
# The package.toml of NAME (Talon's metadata) is copied in and checked by scripts/package-toml.py;
# a bundle with no package.toml source, or a bad one, fails (docs/RELEASING.md "package.toml").
# Bash 3.2 and BSD find are enough (the macOS release job, scripts/release-macos.sh).
bundle() {
  local dir="$stage/$1" tmp="$stage/bundle" files=() f list log got
  python3 -I "$(dirname "${BASH_SOURCE[0]}")/package-toml.py" stage "$1" "$dir" || die "the package.toml of $1"
  [ -f "$dir/package.toml" ] || die "the stage of $1 has no package.toml"
  rm -rf "$tmp"
  mkdir -p "$tmp"
  list=$(cd "$dir" && find . -type f ! -path ./main.roc | sed 's#^\./##' | LC_ALL=C sort) && [ -n "$list" ] || die "no file list of $1"
  while IFS= read -r f; do files+=("$f"); done <<<"$list"
  log=$(cd "$dir" && roc_in "$home" bundle --output-dir "$tmp" --compression 19 main.roc "${files[@]}" 2>&1) || true
  got=("$tmp"/*.tar.zst)
  if [ ${#got[@]} -ne 1 ] || [ ! -f "${got[0]}" ]; then
    printf '%s\n' "$log" >&2
    die "the bundle of $1 failed"
  fi
  mv "${got[0]}" "$new/$1-$(basename "${got[0]}")"
  printf '%s\n' "$1-$(basename "${got[0]}")"
}

# rocconstein_urls MAIN URLS: each path to a package of rocconstein in the header of MAIN becomes
# the URL of its bundle in URLS, the urls.txt of a rocconstein release.
rocconstein_urls() {
  python3 -I - "$1" "$2" <<'PY' || die "the header of $1"
import re, sys
main, urls = sys.argv[1:]
known = dict(l.split() for l in open(urls) if l.strip())
def sub(m):
    if m.group(1) not in known:
        sys.exit(f"{urls}: no row of the rocconstein package {m.group(1)}, which {main} names")
    return f'"{known[m.group(1)]}"'
text = re.sub(r'"(?:\.\./)+(?:\.tmp/rocconstein/)?packages/([^/"]+)/main\.roc"', sub, open(main).read())
open(main, "w").write(text)
PY
}

# rocconstein_fetch HOME URLS: the bundles that lie beside URLS, the urls.txt of a rocconstein
# release, into the Roc cache of HOME, in the order of that file (dependencies first). They are
# served from a folder of `new` that is removed again: they are no part of this release. Without
# them, Roc downloads.
rocconstein_fetch() {
  local dir name url file n=0 rows=0
  dir=$(dirname "$2")
  while read -r name url; do
    [ -n "$name" ] || continue
    rows=$((rows + 1))
    [ ! -f "$dir/${url##*/}" ] || n=$((n + 1))
  done <"$2"
  [ "$n" -ne 0 ] || return 0
  [ "$n" -eq "$rows" ] || die "$dir holds $n of the $rows bundles of $2: all or none"
  mkdir -p "$new/rocconstein"
  while read -r name url; do
    [ -n "$name" ] || continue
    file=${url##*/}
    cp "$dir/$file" "$new/rocconstein/"
    fetch "$1" "$stage" "rocconstein/$file" package || die "cannot fetch the rocconstein bundle $file"
  done <"$2"
  rm -rf "$new/rocconstein"
}

# mobile_stage DIR CORE_URL: the stage of roc-boink-mobile (packages/mobile, core by its URL). The
# Android and iOS halves of a release both bundle it, so its bytes are the same.
mobile_stage() {
  rm -rf "$1"
  mkdir -p "$1"
  cp packages/mobile/*.roc "$1/"
  notices "$1" --only
  replace "$1/main.roc" 'core: "../core/main.roc"' "core: \"$2\""
}

# stage_template PLATFORM DIR: the template of `boink new --platform PLATFORM`,
# templates/new/PLATFORM/, into DIR/template/ (docs/RELEASING.md "template/ in a platform
# bundle"). Its app.roc names each package by `{{<bundle name>}}`, not by a URL: no hash cycle.
stage_template() {
  # `/.`: every file, the template's .gitignore (`.boink/`) too.
  [ -d "templates/new/$1" ] || die "no templates/new/$1"
  rm -rf "$2/template"
  mkdir -p "$2/template"
  cp -r "templates/new/$1"/. "$2/template/"
}

# replace FILE OLD NEW: replace the text; fail when it is not there.
replace() {
  python3 -I - "$1" "$2" "$3" <<'PY'
import sys
path, old, new = sys.argv[1:]
s = open(path).read()
if old not in s:
    sys.exit(f"{path}: text not found: {old!r}")
open(path, "w").write(s.replace(old, new))
PY
}

# strip_runtime OUT [FILE]: platforms/web/www/runtime.js (or its add-on FILE, router.js) without its
# comments into OUT, the runtime.js of a release (`boink strip-js`, $boink or $BOINK; the check
# platforms keep the comments).
strip_runtime() {
  local src=${2:-platforms/web/www/runtime.js}
  "${boink:-${BOINK:-zig-out/bin/boink}}" strip-js "$src" "$1" || die "the comments of $src were not stripped"
}

# browser_list NAME: the words of the list NAME (addon_names, addon_parts) of zig/boink/src/site.zig.
browser_list() {
  python3 -I - "$1" <<'PY' || die "no list $1 in zig/boink/src/site.zig"
import re, sys
m = re.search(r"pub const " + sys.argv[1] + r" = \[_\]\[\]const u8\{([^}]*)\}", open("zig/boink/src/site.zig").read())
names = re.findall(r'"([^"]+)"', m.group(1)) if m else []
print(*names)
sys.exit(not names)
PY
}

# keep_targets MAIN TARGET...: the `targets` section of MAIN with only these targets (each
# `\t\tNAME: {` ... `\t\t},` block of another target goes, with the comment lines just above it).
keep_targets() {
  python3 -I - "$@" <<'PY'
import re, sys
path, keep = sys.argv[1], sys.argv[2:]
lines = open(path).read().split("\n")
out, i, section, seen = [], 0, False, []
while i < len(lines):
    l = lines[i]
    if l.startswith("\ttargets: {"):
        section = True
    elif section and l == "\t}":
        section = False
    m = re.match(r"^\t\t([a-z0-9]+): \{$", l) if section else None
    if m:
        if m.group(1) not in keep:
            while out and out[-1].startswith("\t\t#"):
                out.pop()
            while not lines[i].startswith("\t\t},"):
                i += 1
            i += 1
            continue
        seen.append(m.group(1))
    out.append(l)
    i += 1
if sorted(seen) != sorted(keep):
    sys.exit(f"{path}: the targets section has {seen}, not all of {keep}")
open(path, "w").write("\n".join(out))
PY
}

# notices DIR: the license files into DIR (a bundle or the release itself): LICENSE,
# THIRD_PARTY_NOTICES.md and licenses/.
# notices DIR --only [HEADING...]: LICENSE, and only when HEADING is given, a
# THIRD_PARTY_NOTICES.md with the `## ` sections of the repo's file whose titles start with a
# HEADING (for a bundle that holds only that third-party code). No licenses/.
notices() {
  if [ "${2:-}" != --only ]; then
    cp LICENSE THIRD_PARTY_NOTICES.md "$1/"
    cp -r licenses "$1/"
    return
  fi
  local dir=$1
  shift 2
  cp LICENSE "$dir/"
  [ $# -gt 0 ] || return 0
  python3 -I - "$dir/THIRD_PARTY_NOTICES.md" "$@" <<'PY' || die "the notices of $dir were not written"
import re, sys
out, heads = sys.argv[1], sys.argv[2:]
parts = re.split(r"(?m)^(?=## )", open("THIRD_PARTY_NOTICES.md").read())
keep = [p for p in parts[1:] if any(p.startswith("## " + h) for h in heads)]
missing = [h for h in heads if not any(p.startswith("## " + h) for p in keep)]
if missing:
    sys.exit(f"THIRD_PARTY_NOTICES.md has no section {missing}")
head = "# Third-party notices\n\nThis bundle contains code of the projects below. Its own code is under the Universal Permissive License 1.0 (`LICENSE`).\n\n"
open(out, "w").write(head + "".join(p.rstrip("\n") + "\n\n" for p in keep).rstrip("\n") + "\n")
PY
}

# media_libs STAGE TARGET...: the libraries of hostlib/media and hostlib/opus of each target in media/T/,
# where `boink build` takes them from (media.zig), and their licenses.
media_libs() {
  local st=$1 t lib part
  shift
  for t in "$@"; do
    case $t in
    x64glibc) lib=x86_64-linux/libboink_media.so ;;
    arm64glibc) lib=aarch64-linux/libboink_media.so ;;
    x64mingw) lib=x86_64-windows/boink_media.dll ;;
    arm64mac) lib=aarch64-macos/libboink_media.dylib ;;
    *) die "no libboink_media for $t" ;;
    esac
    mkdir -p "$st/media/$t"
    cp "zig-out/media/$lib" "$st/media/$t/" || die "no libboink_media of $t (zig build media-libs)"
    for part in packs audio opus; do
      cp "zig-out/media/${lib/boink_media/boink_$part}" "$st/media/$t/" || die "no libboink_$part of $t (zig build media-libs)"
    done
  done
  cp hostlib/media/PACKS-LICENSES.md hostlib/media/AUDIO-LICENSES.md "$st/media/"
  cp hostlib/opus/LICENSE.md "$st/media/OPUS-LICENSE.md"
}

# sqlite_libs STAGE TARGET...: libboink_sqlite of each Linux and Windows target in media/T/, beside
# the libraries of media_libs. macOS has the system library.
sqlite_libs() {
  local st=$1 t lib
  shift
  for t in "$@"; do
    case $t in
    x64glibc) lib=x86_64-linux/libboink_sqlite.so ;;
    arm64glibc) lib=aarch64-linux/libboink_sqlite.so ;;
    x64mingw) lib=x86_64-windows/boink_sqlite.dll ;;
    arm64mac) continue ;;
    *) die "no libboink_sqlite for $t" ;;
    esac
    cp "zig-out/media/$lib" "$st/media/$t/" || die "no libboink_sqlite of $t (zig build media-libs)"
  done
}
