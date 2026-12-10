#!/usr/bin/env bash
# The dirty-tree guard (release_guard, scripts/release-lib.sh) RUNS on every entry path of the
# release scripts: a missing function must never read as "dirty" (a Mac run found
# `release_guard: command not found` in `release-boink-tool.sh check`). In a scratch git repo
# under .tmp that holds a copy of scripts/ (never this repository), RELEASE_ALLOW_DIRTY unset,
# each entry is run far enough to hit the guard, 60 s at most, nothing built:
#   direct execution (the script runs until the guard, and with a clean tree fails later for a
#   missing host, which is fine): release.sh; release-macos.sh bundle; release-boink-tool.sh check
#   and the main block; release-plugin.sh; release-tools.sh VERSION OUT.
#   sourced (release-platforms.sh sources the lib, then these files): the row functions of
#   release-plugin.sh, release-tools.sh and release-boink-tool.sh, with and without the lib.
# A dirty tree (an untracked file under scripts/) must fail with the dirty message; a clean tree
# must show neither that message nor `command not found` nor "did not run". A missing guard
# function must say that the check did not run. Revert check: the source line of the `check`
# branch of release-boink-tool.sh removed in a temp copy (the bug) must fail the test.
# Usage: tests/release/release_guard_entry_test.sh
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"
work=$(mktemp -d "$TMPDIR/release-guard.XXXXXX") || exit 1
trap 'rm -rf "${work:?}"' EXIT
unset RELEASE_ALLOW_DIRTY ROC

repo="$work/repo"
mkdir -p "$repo/tools/roc" "$repo/out"
cp -R "$root/scripts" "$repo/scripts"
printf 'tools/\n.tmp/\nout/\n' >"$repo/.gitignore"
printf '#!/bin/sh\necho "roc nightly-2026-01-01-abcdef0"\n' >"$repo/tools/roc/roc"
chmod +x "$repo/tools/roc/roc"
git -C "$repo" init -q
git -C "$repo" config user.email t@example.com
git -C "$repo" config user.name t
git -C "$repo" add -A
git -C "$repo" commit -q -m init

fails=0
fail() { echo "[guard-entry] FAIL: $*" >&2; fails=$((fails + 1)); }

# run NAME TREE(clean|dirty) CMD...: in the scratch repo; output into $work/out.txt.
run() {
  local name=$1 tree=$2
  shift 2
  rm -f "$repo/scripts/zz_untracked.sh"
  [ "$tree" = clean ] || echo x >"$repo/scripts/zz_untracked.sh"
  (cd "$repo" && TMPDIR="$repo/.tmp/tmp" timeout 60 "$@") >"$work/out.txt" 2>&1
  rc=$?
  rm -f "$repo/scripts/zz_untracked.sh"
  return 0
}
# entry NAME CMD...: the dirty case fails with the dirty message, the clean case shows no guard failure.
entry() {
  local name=$1
  shift
  run "$name" dirty "$@"
  if [ "$rc" -ne 0 ] && grep -q 'the tree is dirty' "$work/out.txt" && ! grep -q 'command not found\|did not run' "$work/out.txt"; then
    echo "[guard-entry] ok: $name, dirty tree: the guard ran and failed (rc $rc)"
  else
    fail "$name, dirty tree: rc $rc: $(head -c 300 "$work/out.txt")"
  fi
  run "$name" clean "$@"
  if ! grep -q 'command not found\|did not run\|the tree is dirty' "$work/out.txt"; then
    echo "[guard-entry] ok: $name, clean tree: past the guard (rc $rc)"
  else
    fail "$name, clean tree: $(head -c 300 "$work/out.txt")"
  fi
}
# sourced NAME FILE FUNCTION ARGS: the function with the lib sourced (dirty: the dirty message) and without (the check did not run).
sourced() {
  local name=$1 file=$2 fn=$3
  shift 3
  run "$name" dirty bash -c 'die() { echo "die: $*" >&2; exit 1; }; . scripts/release-lib.sh; . "$1"; shift; "$@"' x "scripts/$file" "$fn" "$@"
  if [ "$rc" -ne 0 ] && grep -q 'the tree is dirty' "$work/out.txt" && ! grep -q 'command not found' "$work/out.txt"; then
    echo "[guard-entry] ok: $name sourced with the lib, dirty tree: the guard ran and failed"
  else
    fail "$name sourced with the lib, dirty tree: rc $rc: $(head -c 300 "$work/out.txt")"
  fi
  run "$name" clean bash -c 'die() { echo "die: $*" >&2; exit 1; }; . "$1"; shift; "$@"' x "scripts/$file" "$fn" "$@"
  if [ "$rc" -ne 0 ] && grep -q 'release_guard is not defined' "$work/out.txt" && ! grep -q 'the tree is dirty' "$work/out.txt"; then
    echo "[guard-entry] ok: $name sourced without the lib: says the check did not run, not dirty"
  else
    fail "$name sourced without the lib: rc $rc: $(head -c 300 "$work/out.txt")"
  fi
}

cases() {
  entry "release.sh" bash scripts/release.sh 0.0.0 http://x/ out
  entry "release-macos.sh bundle" bash scripts/release-macos.sh bundle 0.0.0 out
  entry "release-boink-tool.sh check" bash scripts/release-boink-tool.sh check out 0.0.0
  entry "release-boink-tool.sh VERSION" bash scripts/release-boink-tool.sh 0.0.0 http://x/ out
  entry "release-plugin.sh" bash scripts/release-plugin.sh 0.0.0 http://x/ out
  entry "release-tools.sh VERSION" bash scripts/release-tools.sh 0.0.0 out
  sourced "plugin_rows" release-plugin.sh plugin_rows out 0.0.0 http://x/
  sourced "tools_rows" release-tools.sh tools_rows out 0.0.0 http://x/
  sourced "boink_tool_rows" release-boink-tool.sh boink_tool_rows out 0.0.0 http://x/ pf app
}
cases
[ $fails -eq 0 ] || { echo "[guard-entry] FAIL: $fails case(s)" >&2; exit 1; }

# Revert check: the bug (the check branch uses the guard before the lib is sourced).
fails=0
sed -i '0,/^    \. scripts\/release-lib\.sh$/{//d}' "$repo/scripts/release-boink-tool.sh"
git -C "$repo" add -A
git -C "$repo" commit -q -m mutant
entry "mutant release-boink-tool.sh check" bash scripts/release-boink-tool.sh check out 0.0.0 >/dev/null 2>&1
[ $fails -gt 0 ] || { echo "[guard-entry] FAIL: the revert check (the source line removed) passed" >&2; exit 1; }
echo "[guard-entry] ok: the mutant (no source line before the guard in the check branch) fails $fails case(s)"
