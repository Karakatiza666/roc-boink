#!/usr/bin/env bash
# Tests of the TextMate grammars (syntaxes/boink.tmLanguage.json, syntaxes/roc.tmLanguage.json)
# and of language-configuration.json's regexes. CI calls this script.
#
#   scripts/test-grammar.sh                     all steps
#   scripts/test-grammar.sh --update-snapshots  rewrite test/grammar/snap/*.snap, then test
#
# Steps:
#   1. vscode-tmgrammar-test over test/grammar/boink/*.boink and test/grammar/roc/*.roc
#      (scope assertions, including those ported from tree-sitter-boink)
#   2. vscode-tmgrammar-snap over test/grammar/snap/*.boink (real templates, token snapshots)
#   3. test/grammar/tokenize-all.js over test/grammar/snap and, when it exists, every .boink of
#      the boink repo's examples ($BOINK_EXAMPLES, default ../roc-shpadoinkle/examples): no
#      file may end inside an open hole, block tag, tag or script
#   4. test/grammar/check-config.js: language-configuration.json is valid and its regexes compile
#
# The tools (vscode-tmgrammar-test, vscode-textmate, vscode-oniguruma) are taken from the
# repository's node_modules when package.json lists them, else installed once under
# .tmp/grammar-tools (GRAMMAR_TOOLS overrides). GRAMMAR_JOB, when set, is a command prefix that
# every step runs under (a memory-capped scope on a shared machine), for example
#   GRAMMAR_JOB="scripts/job.sh medium --timeout 300 --"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

update=""
[ "${1:-}" = "--update-snapshots" ] && update="-u"

mkdir -p "$ROOT/.tmp/tmp"
export TMPDIR="${TMPDIR:-$ROOT/.tmp/tmp}"

run() {
  if [ -n "${GRAMMAR_JOB:-}" ]; then
    # shellcheck disable=SC2086
    $GRAMMAR_JOB "$@"
  else
    "$@"
  fi
}

if [ -x "$ROOT/node_modules/.bin/vscode-tmgrammar-test" ] && [ -d "$ROOT/node_modules/vscode-textmate" ] && [ -d "$ROOT/node_modules/vscode-oniguruma" ]; then
  TOOLS="$ROOT"
else
  TOOLS="${GRAMMAR_TOOLS:-$ROOT/.tmp/grammar-tools}"
  if [ ! -x "$TOOLS/node_modules/.bin/vscode-tmgrammar-test" ]; then
    echo "installing the grammar test tools under $TOOLS"
    mkdir -p "$TOOLS"
    run npm install --no-audit --no-fund --prefix "$TOOLS" \
      vscode-tmgrammar-test@^0.1.3 vscode-textmate@^9.4.1 vscode-oniguruma@^2.0.1
  fi
fi
export GRAMMAR_TOOLS="$TOOLS"
BIN="$TOOLS/node_modules/.bin"

G=(-g syntaxes/boink.tmLanguage.json -g syntaxes/roc.tmLanguage.json -g test/grammar/vendor/css.tmLanguage.json)

echo "== 1. scope assertions"
run "$BIN/vscode-tmgrammar-test" "${G[@]}" 'test/grammar/boink/*.boink' 'test/grammar/roc/*.roc'

echo "== 2. snapshots"
run "$BIN/vscode-tmgrammar-snap" $update "${G[@]}" 'test/grammar/snap/*.boink'

echo "== 3. every template ends with a closed scope stack"
EXAMPLES="${BOINK_EXAMPLES:-$ROOT/../roc-shpadoinkle/examples}"
dirs=(test/grammar/snap)
if [ -d "$EXAMPLES" ]; then
  dirs+=("$EXAMPLES")
else
  echo "(no examples directory at $EXAMPLES: only the snapshot templates)"
fi
run node test/grammar/tokenize-all.js "${dirs[@]}"

echo "== 4. language-configuration.json"
run node test/grammar/check-config.js

echo "grammar tests passed"
