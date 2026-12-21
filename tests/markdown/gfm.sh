#!/bin/sh
# Makes tests/markdown/gfm.txt, the data of SpecGfm.roc (not in git), from the GFM spec 0.29-gfm
# (CC BY-SA 4.0, github/cmark-gfm, test/spec.txt at tag 0.29.0.gfm.13). The spec's examples are
# not in this repository: this script downloads spec.txt once, checks its sha256, and keeps it
# in the cache directory (outside git). With a cached copy whose hash is right, it needs no network.
#
#   GFM_SPEC_URL    the URL of spec.txt (default: the pinned one below)
#   GFM_SPEC_CACHE  the cache directory (default: .tmp/gfm in the repository)
#
# No spec (no cached copy and no download, or a wrong hash): the script removes the data file,
# says why, and exits 1, so the test fails. It never passes or skips with no data.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
url=${GFM_SPEC_URL:-https://raw.githubusercontent.com/github/cmark-gfm/0.29.0.gfm.13/test/spec.txt}
sum=7d8e5814befec287ac116786d81ff14e0adc9b13295b4494649e995408fd871c
cache=${GFM_SPEC_CACHE:-$root/.tmp/gfm}
spec=$cache/spec-0.29.0.gfm.13.txt
out=$here/gfm.txt

sha256_check() { if [ "$(uname -s)" = Linux ]; then sha256sum -c --quiet; else shasum -a 256 -c --quiet; fi; }
fail() {
	rm -f "$out"
	echo "tests/markdown/gfm.sh: FAILED: $1" >&2
	echo "  The markdown tests need the GFM spec 0.29.0.gfm.13 (spec.txt, sha256 $sum)." >&2
	echo "  Put it at $spec, or allow this script to download it from $url." >&2
	exit 1
}

rm -f "$out"
mkdir -p "$cache"
if ! [ -f "$spec" ] || ! echo "$sum  $spec" | sha256_check 2> /dev/null; then
	rm -f "$spec" "$spec.part"
	curl -sSfL --max-time 60 -o "$spec.part" "$url" || fail "cannot download $url"
	echo "$sum  $spec.part" | sha256_check 2> /dev/null || {
		rm -f "$spec.part"
		fail "$url has another sha256 than the pinned one"
	}
	mv "$spec.part" "$spec"
fi
python3 -I "$here/gfm.py" "$spec" "$out" || fail "gfm.py could not make $out"
