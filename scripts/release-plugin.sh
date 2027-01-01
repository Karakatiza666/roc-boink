#!/usr/bin/env bash
# The boink plugin platform and its API package as release bundles (PL3):
#
# | Bundle               | Kind     | From              | Holds                                         |
# |----------------------|----------|-------------------|-----------------------------------------------|
# | roc-boink-plugin-api | package  | packages/plugin   | the .roc modules (BoinkPlugin), LICENSE       |
# | roc-boink-plugin     | platform | platforms/plugin  | main.roc (names the api by its release URL), Host.roc, for each target of zig/boink/src/roc_target.zig its inputs in targets/<target>/ (libhost.a; x64win also kernel32.lib), LICENSE, licenses/boink/mingw-w64-COPYING, THIRD_PARTY_NOTICES.md (Zig's compiler_rt and its ports, mingw-w64) |
#
# A Build.roc on the release names both URLs: `pf: platform "<roc-boink-plugin URL>"` and
# `plugin: "<roc-boink-plugin-api URL>"`, and each plugin package names the api URL too.
#
# As a script (from any directory; needs platforms/plugin/targets/, `tools/zig/zig build
# plugin-host`, and rustup's llvm-tools):
#   scripts/release-plugin.sh [version] [base_url] [out_dir]   (an empty argument: the default)
# with the defaults of scripts/release.sh (the version of build.zig.zon, the GitHub release URL, dist/<version>). The
# two bundles go into out_dir, and their rows into its urls.txt and manifest.json (made when
# they are not there; old rows of the two names are replaced). A SHA256SUMS there is made again.
#
# The plugins themselves are bundles too, so a user gets each by its URL in Build.roc. A plugin names
# the api URL, so it fits only the roc-boink-plugin of the same release:
#
# | Bundle          | From                                     | Names, besides the api        |
# |-----------------|------------------------------------------|-------------------------------|
# | plugin-markdown | plugins/markdown                         | roc-boink-markdown, mermaid-diagram |
# | plugin-rocl     | plugins/rocl                             | roc-boink-rocl                |
# | plugin-assets   | .tmp/rocconstein/plugins/assets (rocconstein) | its assets and gltf      |
# | plugin-lint     | .tmp/rocconstein/plugins/lint (rocconstein) | its lint                   |
# | plugin-scenery  | .tmp/rocconstein/plugins/scenery (rocconstein) | its areas, fields, gltf, stage and terrain |
#
# As a function: source scripts/release-lib.sh and this file, then `release_plugin VERSION BASE`,
# and after scripts/release.sh `release_plugins VERSION BASE [ROCCONSTEIN_URLS]`.
# It uses the caller's `stage`, `new` (the release directory), `home`, `die` and the local
# server of `new` (serve_dir), as scripts/release.sh has them, and adds the rows to `new`.

# release_plugin VERSION BASE: stage and bundle roc-boink-plugin-api, then roc-boink-plugin,
# whose main.roc names the api's release URL (BASE/<file>). Adds both rows to $new.
release_plugin() {
  local version=$1 base=${2%/} api pf t targets inputs f
  mkdir -p "$stage/roc-boink-plugin-api"
  cp packages/plugin/*.roc "$stage/roc-boink-plugin-api/"
  notices "$stage/roc-boink-plugin-api" --only
  api=$(bundle roc-boink-plugin-api)
  # roc bundle of the platform resolves the api URL: put the api into the Roc cache of home.
  fetch "$home" "$stage" "$api" package || die "cannot fetch $api from the local server"

  mkdir -p "$stage/roc-boink-plugin"
  cp platforms/plugin/*.roc "$stage/roc-boink-plugin/"
  targets=$(plugin_targets) && [ -n "$targets" ] || die "zig/boink/src/roc_target.zig names no target"
  while read -r t inputs; do
    mkdir -p "$stage/roc-boink-plugin/targets/$t"
    for f in $inputs; do
      [ -s "platforms/plugin/targets/$t/$f" ] || die "platforms/plugin/targets/$t/$f is missing: run tools/zig/zig build plugin-host"
      cp "platforms/plugin/targets/$t/$f" "$stage/roc-boink-plugin/targets/$t/"
    done
    # No debug info, no build path in a member name, a deterministic archive (RB1).
    chmod -R u+w "$stage/roc-boink-plugin/targets/$t"
    python3 -I scripts/release-normalize.py "$stage/roc-boink-plugin/targets/$t" </dev/null || die "the host of $t was not normalized"
  done <<<"$targets"
  # The host has no C library; it holds Zig's compiler_rt (build.zig, plugin-host).
  # kernel32.lib (x64win) is made from mingw-w64's .def files.
  notices "$stage/roc-boink-plugin" --only "Zig standard library and compiler_rt" "musl" "LLVM compiler-rt" mingw-w64
  mkdir -p "$stage/roc-boink-plugin/licenses/boink"
  cp zig/boink/licenses/mingw-w64-COPYING "$stage/roc-boink-plugin/licenses/boink/"
  replace "$stage/roc-boink-plugin/main.roc" 'plugin: "../../packages/plugin/main.roc"' "plugin: \"$base/$api\""
  pf=$(bundle roc-boink-plugin)
  plugin_bundle_check "$new/$pf" || die "the bundle $pf does not hold the host of each target"
  plugin_rows "$new" "$version" "$base" roc-boink-plugin-api "$api" roc-boink-plugin "$pf"
}

# release_plugins VERSION BASE [URLS]: bundle each plugin into $new, with its row, and write
# header-build.roc, the header of a Build.roc with all of them. URLS is the urls.txt of the
# rocconstein release that the bundle rocco of $new names. Without it there is no plugin of rocconstein.
release_plugins() {
  local version=$1 base=${2%/} urls=${3:-} name file d
  plugin_of_boink plugin-markdown plugins/markdown roc-boink-markdown
  plugin_of_boink plugin-rocl plugins/rocl roc-boink-rocl
  local names=(plugin-markdown plugin-rocl)
  if [ -n "$urls" ]; then
    rocconstein_same "$urls"
    for name in plugin-assets plugin-lint plugin-scenery; do
      d=$stage/$name
      mkdir -p "$d"
      cp ".tmp/rocconstein/plugins/${name#plugin-}"/*.roc .tmp/rocconstein/LICENSE .tmp/rocconstein/NOTICE "$d/"
      replace "$d/main.roc" 'plugin: "../../.tmp/roc-boink/packages/plugin/main.roc"' "plugin: \"$(url_of roc-boink-plugin-api "$new")\""
      rocconstein_urls "$d/main.roc" "$urls"
      names+=("$name")
    done
    rocconstein_fetch "$home" "$urls"
  fi
  local rows=()
  for name in "${names[@]}"; do
    ! grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$stage/$name/main.roc" >&2 || die "$name has a path dependency"
    file=$(bundle "$name")
    rows+=("$name" "$file")
  done
  plugin_rows "$new" "$version" "$base" "${rows[@]}"
  {
    echo "# The header of a Build.roc on Boink $version. Delete the plugins that the app does not use."
    echo 'app [build] {'
    printf '\tpf: platform "%s",\n' "$(url_of roc-boink-plugin "$new")"
    printf '\tplugin: "%s",\n' "$(url_of roc-boink-plugin-api "$new")"
    printf '\tmarkdown: "%s",\n' "$(url_of plugin-markdown "$new")"
    [ -z "$urls" ] || printf '\tpacks: "%s",\n' "$(url_of plugin-assets "$new")"
    [ -z "$urls" ] || printf '\tlint: "%s",\n' "$(url_of plugin-lint "$new")"
    [ -z "$urls" ] || printf '\tscenes: "%s",\n' "$(url_of plugin-scenery "$new")"
    printf '\trocl: "%s",\n' "$(url_of plugin-rocl "$new")"
    printf '\troc: "%s",\n}\n' "$(tr -d ' \n' <.roc-version)"
  } >"$new/header-build.roc"
}

# plugin_of_boink NAME FOLDER PACKAGE: the stage of a plugin of this repository, which names the
# api and the bundle PACKAGE. FOLDER names PACKAGE by the folder of packages/ without `roc-boink-`.
plugin_of_boink() {
  local d=$stage/$1 name url
  mkdir -p "$d"
  cp "$2"/*.roc "$d/"
  notices "$d" --only
  for name in roc-boink-plugin-api "$3"; do
    url=$(url_of "$name" "$new") || die "$1 names $name, which $new/urls.txt does not have"
    case $name in roc-boink-plugin-api) name=plugin ;; *) name=${name#roc-boink-} ;; esac
    replace "$d/main.roc" "\"../../packages/$name/main.roc\"" "\"$url\""
    fetch "$home" "$stage" "${url##*/}" package || die "cannot fetch ${url##*/} from the local server"
  done
}

# rocconstein_same URLS: the checkout .tmp/rocconstein is the commit of the release of URLS, which
# the manifest.json beside URLS has.
rocconstein_same() {
  local manifest want have
  manifest=$(dirname "$1")/manifest.json
  [ -f "$manifest" ] || die "no $manifest: download the manifest.json of the rocconstein release too"
  want=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["commit"])' "$manifest") || die "$manifest has no commit"
  have=$(git -C .tmp/rocconstein rev-parse HEAD) || die "no checkout .tmp/rocconstein (scripts/fetch-rocconstein.sh)"
  [ "${want%-dirty}" = "$have" ] || die ".tmp/rocconstein is at $have, but the release of $1 is $want: the plugins of rocconstein must come from that commit"
}

# plugin_rows DIR VERSION BASE NAME FILE...: the rows of the bundles FILE (in DIR) in
# DIR/urls.txt and DIR/manifest.json, in the form of scripts/release.sh (the kind from the
# staged main.roc). Rows of the same names are replaced.
plugin_rows() {
  local dir=$1 version=$2 base=$3 commit nightly
  shift 3
  commit=$(git rev-parse HEAD 2>/dev/null) || commit=unknown
  if [ "$commit" != unknown ]; then
    declare -F release_guard >/dev/null || die "release_guard is not defined (release-lib.sh not sourced): the dirty check did not run"
    commit+=$(release_guard) || die "the tree is dirty"
  fi
  nightly=$("$roc" version) || die "$roc version failed"
  [[ $nightly =~ nightly-[0-9a-z-]+ ]] || die "$roc version names no nightly: $nightly"
  nightly=${BASH_REMATCH[0]}
  python3 -I - "$dir" "$version" "$commit" "${GITHUB_RUN_ID:-}" "$nightly" "$base" "$stage" "$@" <<'PY' || die "the rows of the plugin bundles were not written"
import hashlib, json, os, re, sys
dir, version, commit, run, roc, base, stage, *pairs = sys.argv[1:]
new = dict(zip(pairs[0::2], pairs[1::2]))
urls = os.path.join(dir, "urls.txt")
lines = [l for l in open(urls) if l.split()[0] not in new] if os.path.exists(urls) else []
path = os.path.join(dir, "manifest.json")
man = json.load(open(path)) if os.path.exists(path) else {"version": version, "commit": commit, "run": run, "roc": roc, "base_url": base, "files": []}
man["files"] = [f for f in man["files"] if f["name"] not in new]
for name, file in new.items():
    url = f"{base}/{file}"
    lines.append(f"{name} {url}\n")
    head = re.sub(r"(?m)^\s*#.*\n", "", open(os.path.join(stage, name, "main.roc")).read()).split(None, 1)[0]
    if head not in ("platform", "package"):
        sys.exit(f"{name}: main.roc starts with {head!r}, not platform or package")
    data = open(os.path.join(dir, file), "rb").read()
    man["files"].append({"name": name, "kind": head, "hash": file[len(name) + 1:-len(".tar.zst")], "file": file, "url": url, "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
open(urls, "w").write("".join(lines))
with open(path, "w") as f:
    json.dump(man, f, indent=2)
    f.write("\n")
PY
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  . "$(dirname "$0")/roc-env.sh"
  set -euo pipefail
  shopt -s inherit_errexit
  cd "$(dirname "$0")/.."
  root=$(pwd)
  version=${1:-$(scripts/zon-version.sh)}
  base=${2:-https://github.com/Karakatiza666/roc-boink/releases/download/$version}
  base=${base%/}
  out=${3:-dist/$version}
  roc=${ROC:-tools/roc/roc}
  roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
  export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
  mkdir -p "$TMPDIR" .tmp/release
  . scripts/release-lib.sh
  die() { echo "release-plugin.sh: $*" >&2; exit 1; }
  # Early: a dirty tree fails in seconds (checked again before the rows).
  declare -F release_guard >/dev/null || die "release_guard is not defined (release-lib.sh not sourced): the dirty check did not run"
  [ "$(git rev-parse HEAD 2>/dev/null || echo unknown)" = unknown ] || release_guard >/dev/null || die "the tree is dirty"
  [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $version is not MAJOR.MINOR.PATCH"
  stage=$(mktemp -d "$root/.tmp/release/plugin-$version.XXXXXX")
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
  release_plugin "$version" "$base"
  for f in "$new"/*; do cp "$f" "$out/"; done
  [ ! -f "$out/SHA256SUMS" ] || (cd "$out" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum >SHA256SUMS)
  echo "The plugin bundles of $version in $out:" >&2
  grep '^roc-boink-plugin' "$out/urls.txt"
fi
