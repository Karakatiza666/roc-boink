#!/usr/bin/env bash
# `boink explain --export` (zig/boink/src/static.zig): which content of a template is only in the
# exported HTML (`html`), and why the rest stays in the wasm (`live`). Usage: run.sh <boink> <roc> <work>
# Each case is copied into <work> (the same depth below the repository root), and the rows of each of
# its files, text and JSON, are compared with expected/<case>.txt. UPDATE=1 writes the goldens.
# Without the flag the output has none of these rows, and it is the start of the output with it.
#
#   page       one view: a component with a static and a live use, a function that gets the model
#   routed     pages, a layout, the unknown URL of 404.html, titles
#   markdown   the plugin's components: rows at places of the `.md` files
set -u
boink=$(realpath "$1") roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
case $roc in */*) roc=$(realpath "$roc") ;; esac
fail=0
bad() { echo "  FAIL static_explain $1: $2"; fail=1; }
rm -rf "$work"; mkdir -p "$work"
for case in page routed markdown; do
  cp -r "$here/$case" "$work/$case"
  cd "$work/$case" || exit 1
  got="$work/$case.txt"; : >"$got"
  while read -r f; do
    f=${f#./}
    explain() { timeout 300 "$boink" explain "$@" --app=app.roc --roc="$roc" "$f"; }
    explain >"$work/plain" 2>"$work/err" && explain --export >"$work/all" 2>>"$work/err" &&
      explain --json >"$work/plain.json" 2>>"$work/err" && explain --export --json >"$work/all.json" 2>>"$work/err" ||
      { bad "$case" "$f: boink failed"; head -20 "$work/err"; continue; }
    n=$(wc -c <"$work/plain")
    cmp -s "$work/plain" <(head -c "$n" "$work/all") || bad "$case" "$f: --export changed the other rows"
    grep -q '  \(html\|live\)  ' "$work/plain" && bad "$case" "$f: rows without --export"
    { echo "== $f"; tail -c +$((n + 1)) "$work/all"; } >>"$got"
    # The JSON has the same rows, after the others.
    python3 -I - "$work/plain.json" "$work/all.json" "$n" "$work/all" <<'PY' || bad "$case" "$f: the JSON"
import json, sys
plain, rows = (json.load(open(p)) for p in sys.argv[1:3])
text = open(sys.argv[4], "rb").read()[int(sys.argv[3]):].decode()
new = rows[len(plain):]
def line(r):
    say = r["text"] or "about %d bytes" % r["bytes"]
    return "%s:%d:%d  %s  %s  %s" % (r["file"], r["line"], r["col"], r["kind"], r["what"], say)
sys.exit(rows[:len(plain)] != plain or "".join(line(r) + "\n" for r in new) != text)
PY
  done < <(find . -name .boink -prune -o \( -name '*.boink' -o -name '*.md' \) -print | LC_ALL=C sort)
  if [ "${UPDATE:-}" = 1 ]; then cp "$got" "$here/expected/$case.txt"; fi
  diff -u "$here/expected/$case.txt" "$got" || bad "$case" "the rows differ"
done
exit $fail
