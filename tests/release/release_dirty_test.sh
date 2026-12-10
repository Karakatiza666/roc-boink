#!/usr/bin/env bash
# release_dirty (scripts/release-lib.sh): a release needs a clean tree. In a scratch git repo
# under .tmp (never this repository): clean is clean, a modified tracked file and an untracked
# file under a source dir are dirty, an untracked file at the root (release.log) or under .tmp is
# clean. Then a revert check: release_dirty replaced by `return 0` must fail a case.
# Usage: tests/release/release_dirty_test.sh
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"
work=$(mktemp -d "$TMPDIR/release-dirty.XXXXXX") || exit 1
trap 'rm -rf "${work:?}"' EXIT
# shellcheck source=../../scripts/release-lib.sh
. "$root/scripts/release-lib.sh"

repo="$work/repo"
mkdir -p "$repo/scripts" "$repo/.tmp"
git -C "$repo" init -q
git -C "$repo" config user.email t@example.com
git -C "$repo" config user.name t
echo 1 >"$repo/scripts/a.sh"
echo 1 >"$repo/README"
printf '.tmp/\n' >"$repo/.gitignore"
git -C "$repo" add -A
git -C "$repo" commit -q -m init

fails=0
check() { # NAME EXPECT(clean|dirty) SETUP
  local name=$1 want=$2 got out
  git -C "$repo" clean -fdxq -e .gitignore
  git -C "$repo" checkout -q -- .
  "$3"
  out=$(cd "$repo" && release_dirty) || { echo "[release-dirty] FAIL: $name: release_dirty failed" >&2; fails=$((fails + 1)); return; }
  got=clean
  [ -z "$out" ] || got=dirty
  if [ "$got" = "$want" ]; then echo "[release-dirty] ok: $name is $got"; else echo "[release-dirty] FAIL: $name is $got, want $want" >&2; fails=$((fails + 1)); fi
}
nothing() { :; }
modify() { echo 2 >>"$repo/scripts/a.sh"; }
modify_root() { echo 2 >>"$repo/README"; }
untracked_src() { echo x >"$repo/scripts/new.sh"; }
untracked_root() { echo x >"$repo/release.log"; mkdir -p "$repo/.zig-global-cache"; echo x >"$repo/.zig-global-cache/f"; }
untracked_tmp() { mkdir -p "$repo/.tmp/ci-logs"; echo x >"$repo/.tmp/ci-logs/a.log"; }
cases() {
  check "a clean tree" clean nothing
  check "a modified tracked file under a source dir" dirty modify
  check "a modified tracked file at the root" dirty modify_root
  check "an untracked file under a source dir" dirty untracked_src
  check "an untracked log and cache at the root" clean untracked_root
  check "an untracked file under .tmp" clean untracked_tmp
}
cases
[ $fails -eq 0 ] || { echo "[release-dirty] FAIL: $fails case(s)" >&2; exit 1; }

# Revert check: a release_dirty that is always clean must fail a case.
release_dirty() { return 0; }
fails=0
cases >/dev/null 2>&1
[ $fails -gt 0 ] || { echo "[release-dirty] FAIL: the revert check (always clean) passed every case" >&2; exit 1; }
echo "[release-dirty] ok: the always-clean mutant fails $fails case(s)"
