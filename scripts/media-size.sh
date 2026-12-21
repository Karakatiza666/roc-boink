#!/usr/bin/env bash
# The zero-byte gate of the media subscriptions (docs/COLOR_SCHEME_DESIGN.md 7, step M1).
# Builds release wasm of apps that do not use `Html.on_scheme` twice: with the packages of
# BASE (a commit before the media helpers) and with the packages of the working tree. Both
# builds use a copy of this tree's platforms/web (with the flavor files and hosts that zig
# build made), so only the Roc packages differ. The platform must import the same core
# package as the app, so each tree has its own copy, and the build runs in the tree.
# Each pair must be byte-identical (`cmp`). Positive control: examples/scheme_l3/app.roc (it uses
# the helpers) contains "prefers-color-scheme"; the other apps do not.
#
#   scripts/media-size.sh <roc> [BASE]    BASE: default 8992efc (the commit before M0)
#
# Run from the repo root after zig build (the platform flavors and boink). Work dir:
# .tmp/media-size/. Exit code: 0 all identical, 1 a difference or a failed build.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
export TMPDIR="$root/.tmp/tmp"
mkdir -p "$TMPDIR"
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
base=${2:-8992efc}
# No subscription, a port, Html.every (two apps), a template app (release, its `ops`).
apps="examples/counter_l3/app.roc examples/ports_l3/app.roc examples/time_l3/app.roc examples/subs_l3/app.roc examples/todomvc/app.roc"
work=.tmp/media-size
rm -rf "$work"
# Trees "a" (BASE) and "b" (now): same path lengths, the same layout as the repo.
for t in a b; do
	mkdir -p "$work/$t/examples"
	mkdir -p "$work/$t/platforms"
	cp -r platforms/web "$work/$t/platforms/"
	for d in counter_l3 ports_l3 time_l3 subs_l3 scheme_l3 todomvc; do cp -r "examples/$d" "$work/$t/examples/"; done
	rm -rf "$work/$t/examples/todomvc/.boink"
done
git archive "$base" packages | tar -x -C "$work/a" || exit 1
cp -r packages "$work/b/"
bad=0
export BOINK=${BOINK:-$root/zig-out/bin/boink}
build() { (cd "$work/$1" && "$root/scripts/roc-build-app.sh" "$roc" size "$2" "$root/$work/out/$1/$3.wasm" release); }
for app in $apps; do
	name=$(echo "$app" | sed 's|^examples/||; s|/app.roc$||')
	{ build a "$app" "$name" && build b "$app" "$name"; } || { echo "media-size: build failed: $app" >&2; bad=1; continue; }
	hits=$(grep -c prefers- "$work/out/b/$name.wasm")
	if cmp -s "$work/out/a/$name.wasm" "$work/out/b/$name.wasm"; then
		echo "media-size: ok   $name $(stat -c %s "$work/out/b/$name.wasm") B, identical, 'prefers-' lines: $hits"
	else
		echo "media-size: FAIL $name: $(stat -c %s "$work/out/a/$name.wasm") B before, $(stat -c %s "$work/out/b/$name.wasm") B now"
		bad=1
	fi
done
# Positive control: the app that uses the helpers has the feature string.
build b examples/scheme_l3/app.roc scheme || bad=1
if grep -q prefers-color-scheme "$work/out/b/scheme.wasm" 2>/dev/null; then
	echo "media-size: ok   scheme $(stat -c %s "$work/out/b/scheme.wasm") B contains prefers-color-scheme (control)"
else
	echo "media-size: FAIL scheme does not contain prefers-color-scheme (the control)"
	bad=1
fi
exit $bad
