#!/usr/bin/env bash
# Static text is kept out of the export program (docs/design/static-export-design.md 7.3;
# zig/boink/src/statichtml.zig): the site is the same to the byte as with all of it in the program
# (`boink build --whole`). app/ has each kind of static content; routes/Page.boink is the list.
# Usage: run.sh <boink> <roc> <work dir> (the work dir is as deep as this directory)
#
# | Case   | App                                       | Expected                                              |
# |--------|-------------------------------------------|-------------------------------------------------------|
# | same   | app/, built both ways                     | the same files; the texts are in the one program and not in the other |
# | text   | other static text in a template and in a document | the generated modules differ in comments only, the file of the parts differs |
# | hole   | other text beside a hole                  | the code of a module differs                          |
# | prints | a module that prints a component (`Html.render`) | a note, and the same files as with `--whole`    |
# | saved  | a file that a module imports is saved while roc runs | the next build has it (rebuild.zig)     |
# | site   | `boink site --wasm=`                      | the pages have the texts                              |
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
fail=0
bad() { echo "FAIL static_html: $*"; fail=1; }
[ "$(uname -sm)" = "Linux x86_64" ] || { echo "static_html: no export on this system"; exit 0; }
rm -rf "$work"; mkdir -p "$(dirname "$work")"; cp -r "$here" "$work"
work=$(cd "$work" && pwd)
app=$work/app
parts=$app/.boink/app/site-build/static.html

# build NAME [option]: the site at $work/NAME, the program at $work/NAME.bin.
build() {
  if ! (cd "$app" && timeout 600 "$boink" build --roc="$roc" "${@:2}" app.roc) > "$work/$1.log" 2>&1; then
    bad "$1: no site"; tail -40 "$work/$1.log"; exit 1
  fi
  rm -rf "${work:?}/$1"; mv "$app/dist" "$work/$1"; cp "$app/.boink/app/site-build/export" "$work/$1.bin"
}
same() { diff -r "$work/$1" "$work/$2" > "$work/$1.diff" || { bad "$1: not the files of $2"; head -c 3000 "$work/$1.diff"; }; }
# The code of the modules of the program: without the lines that are a comment.
code() { (cd "$app/.boink/app-export" && for f in *.roc; do echo "== $f"; grep -v '^[[:space:]]*#' "$f"; done); }

build whole --whole
[ ! -e "$parts" ] || bad "whole: a file of parts"
build apart
same apart whole
grep -q '<wbr boink-part="RoutesPage.0">' "$work/apart/index.html" || bad "apart: the author's own <wbr> is not in the page"
# Roc has a text of less than 24 bytes in the code, in pieces.
for w in 'The static text of the box.' 'A static row of a component' 'Two lines of the document'; do
  grep -qaF -- "$w" "$work/apart/index.html" "$work/apart/docs/guide.html" || bad "apart: no \`$w\` in the pages"
  grep -qaF -- "$w" "$work/whole.bin" || bad "whole: \`$w\` is not in the program"
  ! grep -qaF -- "$w" "$work/apart.bin" || bad "apart: \`$w\` is in the program"
done
! grep -q '^note: .*\.render' "$work/apart.log" || bad "apart: a note"

code > "$work/before.code"; cp "$parts" "$work/before.parts"
sed -i 's/static cell/a cell/; s/>The static text/>The other text/; s/A snippet/A new snippet/' "$app/routes/Page.boink" "$app/Panel.boink"
sed -i 's/^A paragraph with/A second line.\n\nThe paragraph with/' "$app/Guide.md"
build text
code | diff "$work/before.code" - || bad "text: the code of a module changed"
! cmp -s "$parts" "$work/before.parts" || bad "text: the parts did not change"
grep -q 'A second line.</p>' "$work/text/docs/guide.html" || bad "text: the page has the old text"
sed -i 's/in a list {/in the list {/' "$app/routes/Page.boink"
build hole
! code | cmp -s "$work/before.code" - || bad "hole: the same code"

cat >> "$app/Views.roc" <<'ROC'

## What the component prints, as text.
printed : Str
printed = Html.render(Both.view(0, {}), {})
ROC
sed -i 's/^import core.Attr$/import core.Attr\nimport html.Html\nimport Both/; s/^	sample : Str$/	text : Str\n	text = printed\n\n	sample : Str/' "$app/Views.roc"
sed -i 's/{Views.sample}/{Views.sample} {Views.text}/' "$app/routes/Page.boink"
build prints
grep -q '^note: a .roc file of the app prints views itself' "$work/prints.log" || bad "prints: no note"
grep -qF '&lt;b class="both"&gt;In HTML' "$work/prints/index.html" || bad "prints: the component is not in the page as text"
build prints-whole --whole
same prints prints-whole

(cd "$app" && timeout 300 "$boink" site --roc="$roc" --wasm=.boink/app/site-build/app.wasm app.roc) > "$work/site.log" 2>&1 || { bad "site: exit $?"; tail "$work/site.log"; }
grep -qF '<p>The foot</p>' "$app/dist/index.html" || bad "site: no text"
# A roc that saves the file at the end of each build, as an editor could.
printf 'FIRST words' > "$app/words.txt"
sed -i 's/^import core.Attr$/import core.Attr\nimport "words.txt" as words : Str/; s/^	text = printed$/	text = words/' "$app/Views.roc"
printf '#!/bin/sh\n"%s" "$@"; rc=$?\n[ "$1" != build ] || printf "SAVED words" > "%s/words.txt"\nexit $rc\n' "$(realpath "$(command -v "$roc")")" "$app" > "$work/roc"
chmod +x "$work/roc"
roc=$work/roc
build saved-first
grep -qF 'FIRST words' "$work/saved-first/index.html" || bad "saved: the first build did not read the file before it was saved"
build saved
grep -qF 'SAVED words' "$work/saved/index.html" || bad "saved: the program of the old file"
build saved-again
grep -q 'roc did not run' "$work/saved-again.log" || bad "saved: roc ran for no change"
[ $fail = 0 ] && echo "static_html ok"
exit $fail
