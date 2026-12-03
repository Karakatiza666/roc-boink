#!/usr/bin/env bash
# The stamp of a web build: what it is made from, so that a run on it can tell a stale build from
# a fresh one and fail, never rebuild (SPW1, SPW2). Run from the repo root.
#
#   scripts/build-stamp.sh ROC OPT [PATH...]
#
# prints the roc version, OPT, and one hash of the content of the files the web apps are built
# from (build.zig, examples, hostlib, packages, platforms/web, zig/boink, scripts/roc-build-app.sh,
# scripts/prerender.mjs) and of PATH... (git's list of the tree: tracked and new files, not ignored
# ones; the .boink copies of the template apps are outputs). Two stamps are equal when the build
# would read the same files. Users: scripts/spec-web.sh (the build of --build, `stamp`) and zig
# build web-apps (build/OPT/web-apps.stamp, which spec-web.sh --apps checks).
set -u
roc=$1 opt=$2
shift 2
cd "$(dirname "$0")/.." || exit 2
root=$(pwd)
inputs=(build.zig examples hostlib packages platforms/web zig/boink scripts/roc-build-app.sh scripts/prerender.mjs "$@")
echo "roc $("$roc" version 2>&1 | head -1)"
echo "opt $opt"
{
	if [ "$(git rev-parse --show-toplevel 2>/dev/null)" = "$root" ]; then
		git ls-files -co --exclude-standard -z -- "${inputs[@]}"
	else
		# A copy of the tree with no git of its own (scripts/nightly-compat.sh): every file but build outputs.
		find "${inputs[@]}" \( -name .boink -o -name targets -o -name node_modules \) -prune -o -type f -print0
	fi
} | grep -zv '/\.boink/' | sort -z | xargs -0 -r sha1sum 2>/dev/null | sha1sum | sed 's/ .*//; s/^/inputs /'
