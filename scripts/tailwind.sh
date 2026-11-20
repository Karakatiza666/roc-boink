#!/usr/bin/env sh
# The pinned Tailwind CSS v4 standalone CLI (CSS M2, docs/gpu/styling-css.md 5.3).
#
#   scripts/tailwind.sh -i app.css -o tw.css [--watch] [-m]
#
# Runs Tailwind's own CLI (MIT; one executable, no Node) with the given arguments. On
# first use it downloads the binary for this machine from the Tailwind release on GitHub
# into tools/tailwind/<version>/ (tools/ is not tracked), checks its SHA-256 against the
# pins below, and keeps it. Only apps that use Tailwind need it: the generated CSS is
# plain text that the app compiles in (`import "tw.css" as tw : Str`), so `roc build`
# needs nothing from here.
#
# `zig build tailwind` runs this for the examples (examples/desktop/tailwind/), and
# `zig build tailwind-check` checks that their checked-in tw.css is current.
# TAILWINDCSS=/path/to/tailwindcss uses another binary (it must print v$VERSION).
set -eu
VERSION=4.3.5
root=$(cd "$(dirname "$0")/.." && pwd)

os=$(uname -s)
arch=$(uname -m)
case "$os-$arch" in
	Linux-x86_64) asset=tailwindcss-linux-x64 ;;
	Linux-aarch64) asset=tailwindcss-linux-arm64 ;;
	Darwin-x86_64) asset=tailwindcss-macos-x64 ;;
	Darwin-arm64) asset=tailwindcss-macos-arm64 ;;
	MINGW*-x86_64 | MSYS*-x86_64 | CYGWIN*-x86_64) asset=tailwindcss-windows-x64.exe ;;
	*) echo "tailwind.sh: no Tailwind CLI for $os $arch" >&2; exit 1 ;;
esac
# A musl Linux (Alpine) needs the musl build.
if [ "$os" = Linux ] && ldd --version 2>&1 | grep -qi musl; then asset=$asset-musl; fi

# SHA-256 of each release asset (https://github.com/tailwindlabs/tailwindcss/releases/tag/v4.3.5,
# sha256sums.txt).
case "$asset" in
	tailwindcss-linux-x64) sum=e47695cee3f0d90623a91f3939b08bdee610eb5ad99340adff9d4145b284d6cc ;;
	tailwindcss-linux-x64-musl) sum=bb050edd13f15006d872a9bb1772b908618a8df6806d30bf095cba26a09e640b ;;
	tailwindcss-linux-arm64) sum=ffcd0d21dbd7c605dc12743ff0c0b47debc963c86b399674084c1c8f2c96ecad ;;
	tailwindcss-linux-arm64-musl) sum=564dad3028c029b0c69042c66a7a79873ed7289b73fcb7b37973fbf79cb9a32f ;;
	tailwindcss-macos-x64) sum=a63702686a3ed048b3135d84a73be49ea9d47f880c9b20e54b3ef60934ad8cdf ;;
	tailwindcss-macos-arm64) sum=f3f4f5d1727e2b693b8f1c9a1492b5dd87008c86ea286bee1589cb458e6235fc ;;
	tailwindcss-windows-x64.exe) sum=2803583268c53f4713e89943e211081fddb186c0a4a7d07b5c342c6ae853ec95 ;;
esac

sha256() {
	if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

if [ -n "${TAILWINDCSS:-}" ]; then
	bin=$TAILWINDCSS
	"$bin" --help 2>&1 | grep -q "v$VERSION" || { echo "tailwind.sh: $bin is not Tailwind v$VERSION" >&2; exit 1; }
else
	dir=$root/tools/tailwind/$VERSION
	bin=$dir/$asset
	if [ ! -x "$bin" ] || [ "$(sha256 "$bin")" != "$sum" ]; then
		mkdir -p "$dir"
		echo "tailwind.sh: downloading Tailwind CSS v$VERSION ($asset, about 110 MB) into tools/tailwind/" >&2
		curl -sSfL -o "$bin.part" "https://github.com/tailwindlabs/tailwindcss/releases/download/v$VERSION/$asset"
		got=$(sha256 "$bin.part")
		if [ "$got" != "$sum" ]; then
			rm -f "$bin.part"
			echo "tailwind.sh: $asset has SHA-256 $got, expected $sum" >&2
			exit 1
		fi
		chmod +x "$bin.part"
		mv "$bin.part" "$bin"
	fi
fi
exec "$bin" "$@"
