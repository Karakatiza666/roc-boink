#!/usr/bin/env bash
# The program `rocl` for `.rocl` files as release bundles:
#
# | Bundle         | Kind    | From          | Holds |
# |----------------|---------|---------------|-------|
# | roc-boink-rocl | package | packages/rocl | the reader and the logic of the commands, for tools and plugins |
# | rocl           | app     | programs/rocl | the program. It names the package by its release URL, basic-cli and the `roc:` pin |
#
# A user makes the program with `roc install rocl URL` or with Talon. Both build it from this
# source, so a release has one small file for all systems.
#
# As a function: source scripts/release-lib.sh and this file, then `release_rocl BASE`. It uses the
# caller's `stage`, `new`, `home`, `roc`, `die` and the local server of `new` (serve_dir), and sets
# `rocl_url` (the package) and `rocl_file` (the file of the app).
#
# As a script: `scripts/release-rocl.sh check ROC` makes the bundles, installs the app from the local
# server into an empty home and runs it.

release_rocl() {
  local base=${1%/} file
  mkdir "$stage/roc-boink-rocl" "$stage/rocl"
  cp packages/rocl/*.roc "$stage/roc-boink-rocl/"
  notices "$stage/roc-boink-rocl" --only
  file=$(bundle roc-boink-rocl)
  rocl_url="$base/$file"
  # `roc bundle` of the app resolves this URL.
  fetch "$home" "$stage" "$file" package || die "cannot fetch $file from the local server"

  cp programs/rocl/*.roc "$stage/rocl/"
  notices "$stage/rocl" --only
  replace "$stage/rocl/main.roc" 'rocl: "../../packages/rocl/main.roc",' "rocl: \"$rocl_url\",
	roc: \"$(tr -d ' \n' <.roc-version)\","
  rocl_file=$(bundle rocl)
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  . "$(dirname "$0")/roc-env.sh"
  set -euo pipefail
  shopt -s inherit_errexit
  [ $# = 2 ] && [ "$1" = check ] || { echo "usage: scripts/release-rocl.sh check ROC" >&2; exit 2; }
  roc=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
  cd "$(dirname "$0")/.."
  mkdir -p .tmp/release
  . scripts/release-lib.sh
  die() { echo "release-rocl.sh: $*" >&2; exit 1; }
  stage=$(mktemp -d "$PWD/.tmp/release/rocl.XXXXXX")
  serve_pid=
  trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2>/dev/null || true; rm -rf "$stage"' EXIT
  trap 'exit 143' TERM
  new="$stage/out"
  home="$stage/home"
  mkdir "$new"
  new_home "$home"
  serve_dir "$new" "$stage"
  release_rocl "http://127.0.0.1:$serve_port"
  user="$stage/user"
  new_home "$user"
  start=$SECONDS
  # XDG_DATA_HOME: roc keeps an installed program there.
  export XDG_DATA_HOME="$user/data"
  # Roc ends with code 2 when it only warns.
  log=$(roc_in "$user" install rocl "http://127.0.0.1:$serve_port/$rocl_file" 2>&1) || [ $? = 2 ] || die "roc install: $log"
  took=$((SECONDS - start))
  tree=$(roc_in "$user" run rocl tree "$PWD/tests/rocl/arena/Arena.rocl") || die "roc run rocl: $tree"
  [[ $tree == *"hunter = Thing.prop("* ]] || die "roc run rocl tree gives: $tree"
  echo "release-rocl: $(wc -c <"$new/$rocl_file") bytes of the app and $(wc -c <"$new/${rocl_url##*/}") of its package; roc install took $took s"
fi
