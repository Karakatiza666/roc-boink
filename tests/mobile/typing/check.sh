#!/usr/bin/env bash
# Typed props of the mobile package: each bad_*.roc must fail `roc check` with each `# expect:` text (split by " | ") and each ok_*.roc must check clean. Usage: check.sh <roc>. Run from the repo root.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
shopt -s nullglob
roc=$1
dir=tests/mobile/typing
work=.tmp/mobile-typing
fail=0
n=0
ok=0
# One staged package per case, with no platform.
stage() {
  local f=$1 d
  d="$work/$(basename "$f" .roc)"
  rm -rf "$d"
  mkdir -p "$d"
  cat >"$d/main.roc" <<'PKG'
package [Case] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
}
PKG
  cp "$f" "$d/Case.roc"
  echo "$d/main.roc"
}
for f in "$dir"/bad_*.roc; do
  main=$(stage "$f")
  out=$(timeout 120 "$roc" check $ROC_LOWER --no-cache "$main" 2>&1)
  rc=$?
  want=$(sed -n '1s/^# expect: //p' "$f")
  if [ $rc -eq 0 ]; then
    echo "typing: $f: checks clean, a compile error was expected" >&2
    fail=1
    continue
  fi
  IFS='|' read -ra parts <<<"$want"
  for p in "${parts[@]}"; do
    p=$(echo "$p" | sed 's/^ *//; s/ *$//')
    if ! grep -qF -- "$p" <<<"$out"; then
      printf '%s\n' "$out" | tail -n 30 >&2
      echo "typing: $f: the error does not name \"$p\"" >&2
      fail=1
    fi
  done
  n=$((n + 1))
done
for f in "$dir"/ok_*.roc; do
  main=$(stage "$f")
  if ! out=$(timeout 120 "$roc" check $ROC_LOWER --no-cache "$main" 2>&1); then
    printf '%s\n' "$out" | tail -n 30 >&2
    echo "typing: $f: does not check clean" >&2
    fail=1
  fi
  ok=$((ok + 1))
done
# tests/mobile/mutants.py has one case in the folder.
[ $((n + ok)) -gt 0 ] || [ $fail = 1 ] || { echo "typing: no case in $dir" >&2; fail=1; }
echo "typing: $n wrong-prop cases fail as expected, $ok ok cases check clean"
exit $fail
