#!/usr/bin/env bash
# Puts into the zig global cache the DVUI dependencies whose own URL does not give what zig can
# read, from another URL with the same content (zig's package hash names the content, so a build
# takes the cached copy and does not fetch). The URL is in the build.zig.zon of a dependency, so
# the repository cannot change it.
#
# | Package             | Its URL                                  | Why                              |
# |---------------------|------------------------------------------|----------------------------------|
# | libdecor 0.2.5 (of  | gitlab.freedesktop.org                   | serves bzip2 under the .tar.gz   |
# | SDL, Linux)         | /-/archive/0.2.5/libdecor-0.2.5.tar.gz   | name: zig fails with ReadFailed  |
#
# `zig-seed.sh 429 LOG`: LOG is the output of a failed zig build. Each GitLab archive that answered
# "429 Too Many Requests" is seeded by git from its tag, one at a time, with the hash of its
# build.zig.zon (zig_prefetch, scripts/release-lib.sh).
#
# Run from the repository root. Always exits 0: without a seed, zig fetches the original URL.
set -u
zig=${ZIG:-tools/zig/zig}
cache=${ZIG_GLOBAL_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/zig}

# seed NAME HASH URL...: try each URL until one gives HASH.
seed() {
  local name=$1 hash=$2 url got
  shift 2
  [ ! -f "$cache/p/$hash.tar.gz" ] || return 0
  for url in "$@"; do
    got=$(timeout 180 "$zig" fetch "$url") || got=
    if [ "$got" = "$hash" ]; then
      echo "[seed] $name: from $url" >&2
      return 0
    fi
    echo "[seed] $name: not from $url (got '${got}')" >&2
  done
  return 0
}

# seed_429 LOG: the error names build.zig.zon and the line of the .url; the .hash follows it.
seed_429() {
  local zon line url hash
  sed -n "s/^\([^ :][^:]*\):\([0-9]*\):[0-9]*: error: bad HTTP response code: '429.*/\1 \2/p" "$1" | sort -u |
  while read -r zon line; do
    url=$(sed -n "${line}s/.*\.url = \"\([^\"]*\)\".*/\1/p" "$zon")
    hash=$(sed -n "$line,\$s/.*\.hash = \"\([^\"]*\)\".*/\1/p" "$zon" | head -n 1)
    case $url in https://*/-/archive/*) ;; *) continue ;; esac
    [ -n "$hash" ] || continue
    seed "${url##*/}" "$hash" "git+$(printf %s "$url" | sed 's|/-/archive/\([^/]*\)/[^/]*$|.git#\1|')"
    sleep "${ZIG_SEED_PAUSE:-2}"
  done
}

if [ "${1:-}" = 429 ]; then
  seed_429 "$2"
  exit 0
fi

seed libdecor-0.2.5 N-V-__8AADG6BADZ6vLbOD3OrWhDYa5jrubmgY-ljspuv-4R \
  "git+https://gitlab.freedesktop.org/libdecor/libdecor.git#149c6f0b05663aaa69fdf7f94be2483776d1a311" \
  "https://deb.debian.org/debian/pool/main/libd/libdecor-0/libdecor-0_0.2.5.orig.tar.xz"
