#!/usr/bin/env bash
# source-deps.sh APP.roc [PLATFORM.roc]: the `--replace-dep OLD NEW` words, one a line, that build an app
# whose header, or that of a local package in it (packages/mandelbrot), names released roc-boink
# bundles (examples/mandelbrot, examples/blitz/mandelbrot, tests/mandelbrot) on
# this tree: core, html and the platform (PLATFORM.roc in place of its main.roc). A replacement
# holds in every package of the build. Prints nothing for an app that names paths.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
headers() {
	sed -n '1,/^}/p' "$1"
	sed -n '1,/^}/p' "$1" | grep -v 'platform' | grep -oE '"[^":]+/main\.roc"' | tr -d '"' | while read -r pkg; do
		sed -n '1,/^}/p' "$(dirname "$1")/$pkg"
	done
}
headers "$1" | grep -oE 'https://github\.com/Karakatiza666/roc-boink/releases/download/[^"]+' | sort -u | while read -r url; do
	name=${url##*/roc-boink-}
	case ${name%-*} in
	core | html) new=$root/packages/${name%-*}/main.roc ;;
	web | blitz) new=${2:-$root/platforms/${name%-*}/main.roc} ;;
	*) echo "source-deps: $1: no source for $url" >&2; exit 1 ;;
	esac
	printf '%s\n' --replace-dep "$url" "$new"
done
