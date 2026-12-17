#!/usr/bin/env bash
# Tests of the .boink grammar. Usage: editors/tree-sitter-boink/test/run.sh [--generate]
#
#   0. (--generate) `tree-sitter generate --js-runtime native` into src/ (QuickJS in the CLI: no node)
#   1. generate from grammar.js into a new run directory, and build that parser; every step
#      below loads this library, so the check always tests the grammar.js of the tree, never a
#      parser built before. src/ must be equal to this output (else: run with --generate)
#   2. `tree-sitter test`: the corpus in test/corpus/ and the highlight tests in test/highlight/
#   3. every .boink of examples/ and tests/boink/ parses with no ERROR or MISSING node, and
#      `tree-sitter parse` reports a successful parse of each; the files of `reject` below must
#      have an error
#   4. the queries compile (`tree-sitter query` on one template), the Zed extension's too,
#      and its copies of highlights.scm and injections.scm are these
#
# Needs the tree-sitter CLI (0.26 or later, for `--js-runtime native`): $TREE_SITTER, else
# .tmp/tools/bin/tree-sitter of this tree or of the main checkout (`cargo install tree-sitter-cli
# --locked --root .tmp/tools`), else PATH; without it, exit 77 (skip).
# Writes only under .tmp/ts/ (config, cache, the run directory, removed at the end). The Roc
# grammar that the injections name ("roc") is the editor's (https://github.com/faldor20/tree-sitter-roc); it is not built here.
set -u
root=$(cd "$(dirname "$0")/../../.." && pwd)
main=$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/..
ts=${TREE_SITTER:-$root/.tmp/tools/bin/tree-sitter}
[ -x "$ts" ] || ts=$main/.tmp/tools/bin/tree-sitter
[ -x "$ts" ] || ts=$(command -v tree-sitter) || { echo "SKIP no tree-sitter CLI"; exit 77; }
mkdir -p "$root/.tmp/ts/config" "$root/.tmp/ts/cache" "$root/.tmp/tmp"
run=$(mktemp -d "$root/.tmp/ts/run.XXXXXX") || exit 1
trap 'rm -rf "$run"' EXIT
# A library dir of this run only: no step can load a parser that an earlier run compiled.
export TMPDIR=$root/.tmp/tmp TREE_SITTER_DIR=$root/.tmp/ts/config TREE_SITTER_LIBDIR=$run/lib XDG_CACHE_HOME=$root/.tmp/ts/cache
printf '{ "parser-directories": ["%s/editors"] }\n' "$root" >"$TREE_SITTER_DIR/config.json"
cd "$root/editors/tree-sitter-boink"
fail=0
if [ "${1:-}" = --generate ]; then
  timeout 300 "$ts" generate --js-runtime native --abi 14 || { echo "FAIL generate"; exit 1; }
fi
timeout 300 "$ts" generate --js-runtime native --abi 14 -o "$run/src" || { echo "FAIL generate from grammar.js"; exit 1; }
if diff -r src "$run/src" >/dev/null; then echo "PASS src/ is generated from grammar.js"
else echo "FAIL src/ differs from the output of grammar.js (run test/run.sh --generate)"; fail=1; fi
timeout 300 "$ts" build -o "$run/boink.so" "$run" || { echo "FAIL build the parser"; exit 1; }
lib=(--lib-path "$run/boink.so" --lang-name boink)
if timeout 300 "$ts" test "${lib[@]}"; then echo "PASS corpus"; else echo "FAIL corpus"; fail=1; fi
# Templates that the grammar rejects on purpose (boink's ATTRIBUTE NAME: no HTML attribute name); WINDOW GONE: `window=` is no option of an each.
reject=(tests/boink/err_attr_name/Bad.boink tests/boink/err_attr_spread/Bad.boink tests/boink/err_window_gone/Bad.boink)
mapfile -t files < <(cd "$root" && find examples tests/boink -name '*.boink' -not -type d -not -path '*/.boink/*' | sort | grep -vxF -f <(printf '%s\n' "${reject[@]}"))
n=${#files[@]}
out=$(cd "$root" && timeout 300 "$ts" parse --quiet --json-summary "${lib[@]}" "${files[@]}" 2>&1)
code=$?
bad=$(printf '%s\n' "$out" | grep -E 'ERROR|MISSING')
if [ $code -eq 0 ] && [ -z "$bad" ] && printf '%s\n' "$out" | grep -qx "    \"successful_parses\": $n," &&
  printf '%s\n' "$out" | grep -qx "    \"total_parses\": $n,"; then
  echo "PASS parse: $n templates, no ERROR or MISSING node"
else
  echo "FAIL parse: exit $code, $(printf '%s\n' "$out" | grep -E '"(successful|total)_parses"' | tr -d ' \n') of $n templates"
  if [ -n "$bad" ]; then printf '%s\n' "$bad" | head -40; else printf '%s\n' "$out" | head -20; fi
  fail=1
fi
for f in "${reject[@]}"; do
  if (cd "$root" && timeout 60 "$ts" parse --quiet "${lib[@]}" "$f" >/dev/null 2>&1); then
    echo "FAIL reject $f: it parses with no error (take it off the reject list)"; fail=1
  else echo "PASS reject $f"; fi
done
for q in queries/*.scm ../zed/languages/boink/*.scm; do
  if timeout 60 "$ts" query "${lib[@]}" "$q" "$root/tests/boink/features/Features.boink" >/dev/null; then echo "PASS query $q"
  else echo "FAIL query $q"; fail=1; fi
done
# The Zed extension carries its own copies of the queries (Zed reads them from the extension).
for q in highlights injections; do
  if cmp -s "queries/$q.scm" "../zed/languages/boink/$q.scm"; then echo "PASS zed copy of $q.scm"
  else echo "FAIL zed copy of $q.scm differs from queries/$q.scm"; fail=1; fi
done
exit $fail
