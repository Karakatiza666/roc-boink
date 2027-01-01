#!/usr/bin/env bash
# Imports by path (docs/design/lib-imports-design.md): modules and components in directories.
# Usage: run.sh <boink> <roc> <work dir>
#   app      `boink check`, `test`, `build`, `explain`: two components with one tag, an alias, `import "file"` at
#            depth 2, a directory pkg/ beside a local package, and a package with directories of its own.
#            Its only templates are below lib/
#   routed   pages that import from lib/
#   js       a site and an export with two Chart.js in directories, two components of one name, and a component
#            beside a .js file of its name
#   mobile   an Android app whose template has an element with no closing tag
#   scripts  the scripts of a page in another language, and a Roc script in a comment, are no imports
#   emit     `boink emit --out` keeps the paths, also with an app file of another name and with lib/main.roc
#   cleanup  what the copy has after an edit, after a failed build and after the next one
#   forms    roc and boink take the same forms of an import, for the same module (section 2 of the design)
#   errors   the message of each wrong import (expected/errors.txt; UPDATE=1 writes it)
set -u
boink=$(realpath "$1") roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
case $roc in */*) roc=$(realpath "$roc") ;; esac
fail=0
bad() { echo "  FAIL lib_imports $1"; fail=1; }
rm -rf "$work"; mkdir -p "$work"; work=$(realpath "$work")
cp -r "$here/app" "$here/site" "$here/routed" "$here/js" "$here/mobile" "$work/"

boink_in() { (cd "$work/$1" && shift && timeout 300 "$boink" "$@" 2>&1); }
# passes <app> <the text that the output has> <command and flags>
passes() {
  local app=$1 want=$2 out; shift 2
  out=$(boink_in "$app" "$@") && grep -q "$want" <<<"$out" || { bad "$app: boink $*"; head -40 <<<"$out"; }
}
emits() { # emits <what> <app> <flags and files>: the files that `boink emit --out` writes, in $emitted
  local what=$1 app=$2; shift 2
  rm -rf "$work/emit"; mkdir "$work/emit"
  boink_in "$app" emit --out="$work/emit" "$@" || bad "$what: exit $?"
  emitted=$(cd "$work/emit" && find . -type f | LC_ALL=C sort | xargs)
}
check() { passes "$1" "^No errors found" check --roc="$roc" app.roc; }
same() { diff -u <(printf '%s\n' "$2") <(printf '%s\n' "$3") || bad "$1"; }

# ---- app, routed ----
check app
passes app "^All ([0-9]*) tests passed" test --roc="$roc" app.roc
passes app "^0 errors" build --roc="$roc" app.roc
passes app "lib/ui/Card.boink:18:31  handler  click" explain lib/ui/Card.boink
same "app: emit is the module of the copy" "$(cat "$work/app/.boink/app/lib/ui/Card.roc")" "$(boink_in app/lib emit ui/Card.boink)"
check routed
passes routed "^All ([0-9]*) tests passed" test --roc="$roc" app.roc
# An expect of an imported module runs.
sed -i 's/"\[4\]"/"[5]"/' "$work/app/lib/functions/Fmt.roc"
boink_in app test --roc="$roc" app.roc | grep -q "lib/functions/Fmt.roc:9" || bad "app: an expect of lib/ that fails"
sed -i 's/"\[5\]"/"[4]"/' "$work/app/lib/functions/Fmt.roc"

# ---- js ----
passes js "^0 errors" build --roc="$roc" app.roc
dist=$work/js/dist
same "js: the files" "js lib-misc-Chart lib-ui-Chart" "$(cd "$dist/_boink" && ls | sed -nE 's/^(lib-.*|js|Badge)\.[0-9a-f]{8}\.js$/\1/p' | LC_ALL=C sort | xargs)"
for d in ui misc; do
  file=$(sed -nE "s|^ *'boink:js/lib/$d/Chart.js': \(\) => import\('(\./\|/_boink/)?([^']*)'\).*|\2|p" "$dist/_boink/boot.js")
  cmp "$dist/_boink/$file" "$work/js/lib/$d/Chart.js" || bad "js: the boot has not lib/$d/Chart.js at its mark"
done
for text in 'data-js="boink:js/lib/ui/Chart.js"' 'data-js="boink:js/lib/misc/Chart.js"' "the misc chart" "beside the panel" "the badge of misc" \
  "The long static text of the panel in ui" "The long static text of the panel in misc"; do
  grep -qF "$text" "$dist/index.html" || bad "js: the exported page has no $text"
done

# ---- mobile ----
check mobile

# ---- scripts ----
cp -r "$work/routed" "$work/scripts"
printf '%s\n' '<!--' '<script lang="roc">' 'import /lib/old/Gone' '</script>' '-->' >>"$work/scripts/lib/ui/Badge.boink"
# `Fmt` is a name of a Roc import of the Badge too.
sed -i 's|<b>\(.*\)</b>|<span><b>\1</b><script type="module">\nimport Fmt from "https://esm.sh/fmt"\n</script></span>|' "$work/scripts/lib/ui/Badge.boink"
check scripts

# ---- emit ----
badge_files="./lib/ui/Badge.roc ./lib/ui/Badge.roc.map"
emits emit js lib/ui/Panel.boink lib/misc/Badge.boink
same "emit: the files" "./lib/misc/Badge.roc ./lib/misc/Badge.roc.map ./lib/ui/Panel.roc ./lib/ui/Panel.roc.map" "$emitted"
cp -r "$work/routed" "$work/named"; mv "$work/named/app.roc" "$work/named/web.roc"
emits "emit: web.roc" named lib/ui/Badge.boink
same "emit: the files of web.roc" "$badge_files" "$emitted"
cp -r "$work/routed" "$work/libmain"; printf 'package [] {}\n' >"$work/libmain/lib/main.roc"
emits "emit: lib/main.roc" libmain lib/ui/Badge.boink
same "emit: the files with lib/main.roc" "$badge_files" "$emitted"
# This template has no import that tells the root.
printf '<script lang="roc" component>\n</script>\n\n<p></p>\n' >"$work/libmain/lib/ui/Plain.boink"
emits "emit: --app" libmain --app=app.roc lib/ui/Plain.boink
same "emit: the files with --app" "./lib/ui/Plain.roc ./lib/ui/Plain.roc.map" "$emitted"
# The engine finds the owner of slot content by an id: two components of one name have two ids.
printf '<script lang="roc" component>\n</script>\n\n<p>{@render children()}</p>\n' >"$work/libmain/lib/ui/Frame.boink"
for d in ui misc; do
  mkdir -p "$work/libmain/lib/$d"
  printf '<script lang="roc" component>\nimport /lib/ui/Frame\n</script>\n\n<div><Frame><b>text</b></Frame></div>\n' >"$work/libmain/lib/$d/Wrap.boink"
done
emits "emit: slot content" libmain lib/ui/Wrap.boink lib/misc/Wrap.boink
for d in ui misc; do
  for id in "u(0)lib/$d/Wrap\"" "u(3)lib/$d/Wrap\""; do
    grep -qF "$id" "$work/emit/lib/$d/Wrap.roc" || bad "emit: slot content: lib/$d/Wrap.roc has no $id"
  done
done

# ---- cleanup ----
copy() { (cd "$work/routed/.boink/app" && find lib -type f 2>/dev/null | LC_ALL=C sort | tr '\n' ' '; cat imports.list 2>/dev/null); }
all="lib/functions/Fmt.roc lib/ui/Badge.roc lib/ui/Badge.roc.map "
same "the copy" "${all}file lib/ui/Badge.boink
file lib/functions/Fmt.roc" "$(copy)"
# Fmt.roc is not used any more, but the build fails: the copy still has it.
sed -i -e '/^import/d' -e 's/{Fmt.quote(label)}/[{label}]/' "$work/routed/lib/ui/Badge.boink"
sed -i 's|^import.*|&\nimport /lib/New|' "$work/routed/routes/Page.boink"
boink_in routed check --roc="$roc" app.roc | grep -q "IMPORT NOT FOUND" || bad "cleanup: the build passed"
same "after a failed build" "${all}file lib/ui/Badge.boink
missing lib/New
old lib/functions/Fmt" "$(copy)"
sed -i '/lib.New/d' "$work/routed/routes/Page.boink"
check routed
same "after the next build" "lib/ui/Badge.roc lib/ui/Badge.roc.map file lib/ui/Badge.boink" "$(copy)"
[ -d "$work/routed/.boink/app/lib/functions" ] && bad "cleanup: an empty directory"

# ---- forms ----
# <text of the import in lib/a/User.roc>|<the number of the module that it is, or `no`>
forms='/lib/b/Foo|2
./Foo|1
Foo|1
../b/Foo|2
deep/Foo|3
./../a/deep/Foo|no
././Foo|no
.././b/Foo|no
/lib/b/Foo as Foo|2
/lib/b/Foo exposing []|2
/Foo|0
../../Foo|0
../../../Foo|no
/../Foo|no
lib.b.Foo|no
/lib/my-comps/Foo|no
/1a/Foo|no
/_x/Foo|no
/lib/b/foo|no
/lib/Foo|no
$lib/b/Foo|no'
forms_dir=$work/forms; mkdir -p "$forms_dir"/lib/{a/deep,b,my-comps} "$forms_dir"/{1a,_x}
n=0
for d in . lib/a lib/b lib/a/deep lib/my-comps 1a _x; do
  printf 'Foo := [].{\n\tn : U64\n\tn = %s\n}\n' $n >"$forms_dir/$d/Foo.roc"; n=$((n + 1))
done
# Main.roc is for roc alone, without boink. app.roc has a template, so boink copies it.
printf 'import /lib/a/User\n\nMain := [].{\n\tx : U64\n\tx = User.n\n}\n' >"$forms_dir/Main.roc"
sed -e 's|^import Routes$|import Home\nimport /lib/a/User|' -e 's/Routes\./Home./' -e '/^html_at/,$d' "$here/routed/app.roc" | sed 's|"../../../../|"../../../../|' >"$forms_dir/app.roc"
printf '<script lang="roc">\nModel : { n : U64 }\n\ninit! : Str, Ctx(Model) => Model\ninit! = |_, _| { n: User.n }\n</script>\n\n<p>{n}</p>\n' | sed '1a import core.Ctx\nimport /lib/a/User' >"$forms_dir/Home.boink"
while IFS='|' read -r form want; do
  value=$want; [ "$want" = no ] && value=0
  printf 'import %s\n\nUser := [].{\n\tn : U64\n\tn = Foo.n\n}\n\nexpect Foo.n == %s\n' "$form" "$value" >"$forms_dir/lib/a/User.roc"
  by_roc=no; (cd "$forms_dir" && timeout 300 "$roc" test Main.roc 2>&1) | grep -qE "^(All .*|1 test) passed" && by_roc=$want
  by_boink=no; boink_in forms test --roc="$roc" app.roc | grep -q "^All .* passed" && by_boink=$want
  [ "$by_roc $by_boink" = "$want $want" ] || bad "forms: import $form: roc $by_roc, boink $by_boink, not $want"
done <<<"$forms"

# ---- errors ----
got=$work/errors.txt; : >"$got"
mkdir -p "$work/errors"
# error <what>: the messages of `boink check` for the app in $work/errors/app, which is made again for each.
fresh() {
  rm -rf "$work/errors/app"; cp -r "$here/routed" "$work/errors/app"
  sed -i 's|"\.\./|"../../|' "$work/errors/app/app.roc"
  mkdir -p "$work/errors/app/routes/[...path]"; echo "<p>none</p>" >"$work/errors/app/routes/[...path]/Page.boink"
  cd "$work/errors/app" || exit 1
}
error() {
  local out; out=$(boink_in errors/app check --roc="$roc" app.roc) && bad "errors: $1: the build passed"
  printf '==== %s\n%s\n' "$1" "$out" >>"$got"
}
badge=lib/ui/Badge.boink
imports() { sed -i "s|^import .*|$2|" "$1"; }

fresh; imports $badge "import /lib/ui/Fmt"; error "no file; one of the name is in another directory"
fresh; imports $badge "import /lib/ui/Nope"; error "no file"
fresh; imports $badge "import ../../../Fmt"; error "above the root"
fresh; imports $badge 'import $lib/functions/Fmt'; error '$lib'
fresh; imports $badge "import lib.functions.Fmt"; error "dots"
fresh; imports $badge "import /my-comps/Fmt"; error "a directory that Roc cannot name"
fresh; imports $badge "import /lib/functions/fmt"; error "a module in lower case"
fresh; imports $badge "import /lib/Functions/Fmt"; error "a directory in another case"
fresh; mv lib/functions/Fmt.roc lib/functions/fmt.roc; error "a file in another case"
fresh; imports routes/Page.boink "import ../lib/ui/Badge as UiBadge"; error "a relative path in a route file"
fresh; sed -i 's|^import.*|&\nimport /lib/functions/Fmt as UiBadge|' routes/Page.boink; error "two imports with one name"
fresh; cp $badge lib/Badge.boink; imports $badge "import /lib/Badge"; error "the name of the file itself"
fresh; mkdir lib/other; echo "View := [].{}" >lib/other/View.roc; imports $badge "import /lib/other/View"; error "a module that the template needs"
fresh; imports routes/Page.boink ""; sed -i 's/UiBadge/Card/' routes/Page.boink; mkdir lib/x; cp $badge lib/x/Card.boink; error "a tag with no import"
fresh; imports lib/functions/Fmt.roc ""; sed -i '1i import /lib/functions/Other' lib/functions/Fmt.roc
printf 'import ./Fmt\n\nOther := [].{\n\tx : Str\n\tx = Fmt.quote("")\n}\n' >lib/functions/Other.roc; error "a cycle of modules"
fresh; sed -i -e 's|^import.*|&\nimport ./Card as Box|' -e 's|</b>|<Box /></b>|' $badge
printf '<script lang="roc" component>\nimport ./Badge as Mark\n</script>\n\n<p><Mark label="" /></p>\n' >lib/ui/Card.boink; error "a cycle of components, through names after as"
fresh; sed -i 's/Fmt.quote/Fmt.nope/' $badge; error "roc's report, at the template"
fresh; sed -i 's/"\[/1 + "[/' lib/functions/Fmt.roc; error "roc's report, at the module"
fresh; sed -i 's/<UiBadge label="home"/<UiBadge lable="home"/' routes/Page.boink; error "a prop of the component"
fresh; printf '<script lang="roc" component>\nimport /lib/ui/Badge as B\n\nhidden : Str\nhidden = "h"\n</script>\n\n<p>{B.secret}{hidden}</p>\n' >lib/ui/Card.boink
printf '<script lang="roc" component>\nProps : { label : Str }\nsecret : Str\nsecret = "s"\n</script>\n\n<b>{label}{secret}</b>\n' >$badge
imports routes/Page.boink "import /lib/ui/Card as UiBadge"; sed -i 's/<UiBadge label="home"/<UiBadge/' routes/Page.boink; error "a private name of another template"
chart='export default (node, props) => {};'
fresh; echo "$chart" >lib/ui/Chart.js; cp $badge lib/ui/Chart.boink; sed -i -e 's|^import.*|&\nimport Chart|' -e 's|</b>|<Chart /></b>|' $badge; error "a .js file beside a template of its name"
fresh; echo "$chart" >lib/ui/Chart.js; sed -i 's|</b>|<Chart /></b>|' $badge; error "a .js file with no import"
fresh; echo "$chart" >lib/ui/Chart.js; sed -i -e 's|^import.*|&\nimport /lib/ui/Chart as Plot exposing []|' -e 's|</b>|<Plot /></b>|' $badge; error "an import of a .js file with more than a name"

cd "$here" || exit 1
if [ "${UPDATE:-}" = 1 ]; then cp "$got" expected/errors.txt; fi
diff -u expected/errors.txt "$got" || bad "errors: the messages differ"
exit $fail
