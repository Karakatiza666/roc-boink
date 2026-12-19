#!/usr/bin/env bash
# The file paths in the report of `boink check` for an app with routes (E7): a layout, a page
# below a parameter and a page below `[owner]/[[shown]]` each have a type error. Each path in
# a report header names a file that exists (from the directory boink ran in), and none repeats
# `routes/`. The app is checked with a relative path from its parent directory, an absolute
# path and from its own directory. Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"; mkdir -p "$work"
work=$(cd "$work" && pwd)
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
fail=0
bad() { echo "FAIL err_route_paths: $*"; fail=1; }
# The app is the case routes_optional with a page `packages/[owner]/[[shown]]`, one level deeper than
# its own directory. Each case has one file with a type error.
src=$here/../routes_optional
want_file() { # CASE TARGET: the app of CASE, with the error in TARGET
  local d=$work/$1
  mkdir -p "$d/app"
  cp "$src/app.roc" "$d/app/"; sed -i 's#"\.\./\.\./\.\./#"../../../../../#' "$d/app/app.roc"
  cp -rL "$src/routes" "$d/app/routes"
  mkdir -p "$d/app/routes/packages/[owner]/[[shown]]"
  printf '<p>{params.owner}</p>\n' > "$d/app/routes/packages/[owner]/[[shown]]/Page.boink"
  case $2 in
    routes/\[lang\]/Layout.boink) sed -i 's|{seen}|{seen + "x"}|' "$d/app/$2" ;;
    routes/\[\[n=U64\]\]/items/Page.boink) printf '<p id="items">Items {"a" + 1}</p>\n' > "$d/app/$2" ;;
    *) printf '<p>{"a" + 1}</p>\n' > "$d/app/$2" ;;
  esac
}

# check CASE CWD APP TARGET: boink check; every path of a .boink file in a header exists, none
# repeats a directory, and the report names TARGET (as the user writes it).
check() {
  local c=$1 cwd=$2 app=$3 target=$4 before=$fail
  (cd "$cwd" && timeout 300 "$boink" check --roc="$roc" "$app") > "$work/$c.log" 2>&1
  local n=0 path
  while IFS= read -r path; do
    n=$((n + 1))
    [ -e "$cwd/$path" ] || bad "$c: the path $path does not exist from $cwd"
    case $path in *routes/routes/*|*/routes/packages/*/routes/*) bad "$c: the path $path repeats a directory" ;; esac
  done < <(grep '^── ✗' "$work/$c.log" | sed -n 's/.* \([^ ]*\.boink\):[0-9]*:[0-9]*$/\1/p')
  [ $n -ge 1 ] || { bad "$c: no path of a .boink file in the report"; head -30 "$work/$c.log"; }
  grep -qF "$target:" "$work/$c.log" || { bad "$c: the report does not name $target"; grep "^──" "$work/$c.log"; }
  [ $fail = $before ] && echo "ok   err_route_paths $c"
}
n=0
for t in 'routes/[lang]/Layout.boink' 'routes/[[n=U64]]/items/Page.boink' 'routes/packages/[owner]/[[shown]]/Page.boink'; do
  n=$((n + 1))
  want_file "t$n" "$t"
  check "t${n}_parent" "$work/t$n" "app/app.roc" "$t"
  check "t${n}_absolute" "$work/t$n" "$work/t$n/app/app.roc" "$t"
  check "t${n}_inside" "$work/t$n/app" "app.roc" "$t"
done
exit $fail
