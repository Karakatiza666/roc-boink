#!/bin/sh
# Makes tests/plugin/markdown/commonmark.txt, the data of Spec.roc (not in git), from the
# CommonMark spec 0.31.2 (CC BY-SA 4.0, https://spec.commonmark.org/0.31.2/). The spec's
# examples are not in this repository: this script downloads spec.json once, checks its
# sha256, and keeps it in the cache directory (outside git). With a cached copy whose hash
# is right, it needs no network.
#
#   COMMONMARK_SPEC_URL    the URL of spec.json (default: the official one below)
#   COMMONMARK_SPEC_CACHE  the cache directory (default: .tmp/commonmark in the repository)
#
# No spec (no cached copy and no download, or a wrong hash): the script removes the data
# file, says why, and exits 1, so the test fails. It never passes or skips with no data.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
url=${COMMONMARK_SPEC_URL:-https://spec.commonmark.org/0.31.2/spec.json}
sum=d431b29d97b6f73e69d547109cf5081578fac931e72afe95639ebe766c1b2a20
cache=${COMMONMARK_SPEC_CACHE:-$root/.tmp/commonmark}
spec=$cache/spec-0.31.2.json
out=$here/commonmark.txt

sha256_check() { if [ "$(uname -s)" = Linux ]; then sha256sum -c --quiet; else shasum -a 256 -c --quiet; fi; }
fail() {
	rm -f "$out"
	echo "tests/plugin/markdown/spec.sh: FAILED: $1" >&2
	echo "  The markdown tests need the CommonMark spec 0.31.2 (spec.json, sha256 $sum)." >&2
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
python3 -I "$here/spec.py" "$spec" "$out" || fail "spec.py could not make $out"
