#!/usr/bin/env bash
# release_dirty and release_guard (scripts/release-lib.sh): a release needs a clean tree. In a
# scratch git repo under .tmp (never this repository), and every case from another directory
# with the root as the argument: clean is clean; a modified tracked file and an untracked file
# under a source dir (scripts, editors/vscode) are dirty; an untracked file at the root
# (release.log) or under .tmp is clean. The default root is the repository of release-lib.sh,
# not the cwd. release_guard fails a dirty tree; RELEASE_ALLOW_DIRTY=1 gives `-dirty`. Then a
# revert check: release_dirty replaced by `return 0` must fail a case.
# Usage: tests/release/release_dirty_test.sh
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"
work=$(mktemp -d "$TMPDIR/release-dirty.XXXXXX") || exit 1
trap 'rm -rf "${work:?}"' EXIT
unset RELEASE_ALLOW_DIRTY
# shellcheck source=../../scripts/release-lib.sh
. "$root/scripts/release-lib.sh"

repo="$work/repo"
other="$work/other"
mkdir -p "$repo/scripts" "$repo/.tmp" "$other"
git -C "$repo" init -q
git -C "$repo" config user.email t@example.com
git -C "$repo" config user.name t
echo 1 >"$repo/scripts/a.sh"
echo 1 >"$repo/README"
printf '.tmp/\n' >"$repo/.gitignore"
git -C "$repo" add -A
git -C "$repo" commit -q -m init

fails=0
fail() { echo "[release-dirty] FAIL: $*" >&2; fails=$((fails + 1)); }
reset() {
  git -C "$repo" clean -fdxq -e .gitignore
  git -C "$repo" checkout -q -- .
}
check() { # NAME EXPECT(clean|dirty) SETUP
  local name=$1 want=$2 got out
  reset
  "$3"
  # From another directory (not a repository), the root as the argument.
  out=$(cd "$other" && release_dirty "$repo") || { fail "$name: release_dirty failed"; return; }
  got=clean
  [ -z "$out" ] || got=dirty
  if [ "$got" = "$want" ]; then echo "[release-dirty] ok: $name is $got"; else fail "$name is $got, want $want"; fi
}
nothing() { :; }
modify() { echo 2 >>"$repo/scripts/a.sh"; }
modify_root() { echo 2 >>"$repo/README"; }
untracked_src() { echo x >"$repo/scripts/new.sh"; }
untracked_editors() { mkdir -p "$repo/editors/vscode"; echo x >"$repo/editors/vscode/new.json"; }
untracked_root() { echo x >"$repo/release.log"; mkdir -p "$repo/.zig-global-cache"; echo x >"$repo/.zig-global-cache/f"; }
untracked_tmp() { mkdir -p "$repo/.tmp/ci-logs"; echo x >"$repo/.tmp/ci-logs/a.log"; }
# The default root is the repository of release-lib.sh, never the cwd: the scratch repo's dirt
# is not seen without the argument. release_guard: a dirty tree fails; RELEASE_ALLOW_DIRTY=1
# warns and prints -dirty; a clean tree prints nothing.
guard_cases() {
  local out rc
  reset
  untracked_src
  out=$(cd "$repo" && release_dirty | grep -c 'scripts/new.sh')
  if [ "$out" = 0 ]; then echo "[release-dirty] ok: the default root is not the cwd"; else fail "no argument checked the cwd"; fi
  rc=0; out=$(release_guard "$repo" 2>/dev/null) || rc=$?
  if [ "$rc" = 1 ] && [ -z "$out" ]; then echo "[release-dirty] ok: release_guard fails a dirty tree"; else fail "release_guard on a dirty tree: rc $rc, out '$out'"; fi
  rc=0; out=$(RELEASE_ALLOW_DIRTY=1 release_guard "$repo" 2>/dev/null) || rc=$?
  if [ "$rc" = 0 ] && [ "$out" = -dirty ]; then echo "[release-dirty] ok: RELEASE_ALLOW_DIRTY=1 gives -dirty"; else fail "allow-dirty: rc $rc, out '$out'"; fi
  reset
  rc=0; out=$(release_guard "$repo" 2>/dev/null) || rc=$?
  if [ "$rc" = 0 ] && [ -z "$out" ]; then echo "[release-dirty] ok: release_guard passes a clean tree"; else fail "release_guard on a clean tree: rc $rc, out '$out'"; fi
}
cases() {
  check "a clean tree" clean nothing
  check "a modified tracked file under a source dir" dirty modify
  check "a modified tracked file at the root" dirty modify_root
  check "an untracked file under a source dir" dirty untracked_src
  check "an untracked file under editors/vscode" dirty untracked_editors
  check "an untracked log and cache at the root" clean untracked_root
  check "an untracked file under .tmp" clean untracked_tmp
  guard_cases
}
cases
[ $fails -eq 0 ] || { echo "[release-dirty] FAIL: $fails case(s)" >&2; exit 1; }

# Revert check: a release_dirty that is always clean must fail a case.
release_dirty() { return 0; }
fails=0
cases >/dev/null 2>&1
[ $fails -gt 0 ] || { echo "[release-dirty] FAIL: the revert check (always clean) passed every case" >&2; exit 1; }
echo "[release-dirty] ok: the always-clean mutant fails $fails case(s)"
