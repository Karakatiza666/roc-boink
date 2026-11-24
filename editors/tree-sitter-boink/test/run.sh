#!/usr/bin/env bash
# Tests of the .boink grammar. Usage: editors/tree-sitter-boink/test/run.sh [--generate]
#
#   1. (--generate) `tree-sitter generate --js-runtime native` (QuickJS in the CLI: no node)
#   2. `tree-sitter test`: the corpus in test/corpus/
#   3. every .boink of examples/ and tests/boink/ parses with no ERROR or MISSING node
#   4. the queries compile (`tree-sitter query` on one template), the Zed extension's too,
#      and its copies of highlights.scm and injections.scm are these
#
# Needs the tree-sitter CLI (0.26 or later, for `--js-runtime native`): $TREE_SITTER, else
# .tmp/tools/bin/tree-sitter (`cargo install tree-sitter-cli --locked --root .tmp/tools`), else PATH.
# Writes only under .tmp/ts/ (config, compiled parsers, cache). The Roc grammar that the
# injections name ("roc") is the editor's (https://github.com/faldor20/tree-sitter-roc); it is not built here.
set -u
root=$(cd "$(dirname "$0")/../../.." && pwd)
ts=${TREE_SITTER:-$root/.tmp/tools/bin/tree-sitter}
[ -x "$ts" ] || ts=$(command -v tree-sitter) || { echo "SKIP no tree-sitter CLI"; exit 77; }
mkdir -p "$root/.tmp/ts/config" "$root/.tmp/ts/lib" "$root/.tmp/ts/cache" "$root/.tmp/tmp"
export TMPDIR=$root/.tmp/tmp TREE_SITTER_DIR=$root/.tmp/ts/config TREE_SITTER_LIBDIR=$root/.tmp/ts/lib XDG_CACHE_HOME=$root/.tmp/ts/cache
printf '{ "parser-directories": ["%s/editors"] }\n' "$root" >"$TREE_SITTER_DIR/config.json"
cd "$root/editors/tree-sitter-boink"
fail=0
if [ "${1:-}" = --generate ]; then
  timeout 300 "$ts" generate --js-runtime native --abi 14 || { echo "FAIL generate"; exit 1; }
fi
if timeout 300 "$ts" test; then echo "PASS corpus"; else echo "FAIL corpus"; fail=1; fi
mapfile -t files < <(cd "$root" && find examples tests/boink -name '*.boink' -not -path '*/.boink/*' | sort)
out=$(cd "$root" && timeout 300 "$ts" parse --quiet --grammar-path editors/tree-sitter-boink "${files[@]}" 2>&1)
bad=$(printf '%s\n' "$out" | grep -E 'ERROR|MISSING' || true)
if [ -n "$bad" ]; then echo "FAIL parse: ERROR or MISSING nodes"; printf '%s\n' "$bad" | head -20; fail=1
else echo "PASS parse: ${#files[@]} templates, no ERROR or MISSING node"; fi
for q in queries/*.scm ../zed/languages/boink/*.scm; do
  if timeout 60 "$ts" query --grammar-path . "$q" "$root/tests/boink/features/Features.boink" >/dev/null; then echo "PASS query $q"
  else echo "FAIL query $q"; fail=1; fi
done
# The Zed extension carries its own copies of the queries (Zed reads them from the extension).
for q in highlights injections; do
  if cmp -s "queries/$q.scm" "../zed/languages/boink/$q.scm"; then echo "PASS zed copy of $q.scm"
  else echo "FAIL zed copy of $q.scm differs from queries/$q.scm"; fail=1; fi
done
exit $fail
