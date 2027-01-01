#!/usr/bin/env bash
# `boink build` of a web app twice (B6): the second build removes the files that the first
# wrote and that it does not write (a deleted www/ file, the old hashed wasm), and nothing
# else: a file of the user's in dist/ stays, and so does a file that a manifest line names
# outside dist/ (a `..` line, an absolute line). roc is a stand-in that writes the text of
# $WASM to its --output file, or fails when $ROC_FAIL is set. Cases: a relative app path, an
# absolute one, another working directory, a failed build between, `boink dev` between.
# Usage: run.sh <boink> <roc> <work dir> (the work dir is two levels below the repository root)
set -u
boink=$1 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"; mkdir -p "$work/bin"
work=$(cd "$work" && pwd)
fail=0
bad() { echo "FAIL site_rebuild: $*"; fail=1; }
cat > "$work/bin/roc" <<'SH'
#!/bin/sh
case $1 in version) echo "Roc compiler version nightly-test"; exit 0 ;; esac
[ -n "${ROC_FAIL:-}" ] && { echo "── ✗ stand-in failure ──"; exit 1; }
for a in "$@"; do case $a in --output=*) printf '%s' "$WASM" > "${a#--output=}" ;; esac; done
echo "0 errors and 0 warnings found in 1 ms"
SH
chmod +x "$work/bin/roc"
roc=$work/bin/roc

# build CASE APP CWD [ENV...]: boink build of APP (as given) from directory CWD.
build() {
  local c=$1 app=$2 cwd=$3; shift 3
  (cd "$cwd" && env "$@" "$boink" build --roc="$roc" "$app") > "$work/$c.log" 2>&1
  local rc=$?
  [ $rc = 0 ] || { echo "build $c exit $rc"; cat "$work/$c.log"; return 1; }
}
want_gone() { [ ! -e "$2" ] || bad "$1: $2 is still there"; }
want_there() { [ -e "$2" ] || bad "$1: $2 is gone"; }
wasms() { ls "$1/dist/_boink" 2> /dev/null | grep -c '^app\..*\.wasm$'; }

# run CASE APP_FOR_BUILD CWD: the checks of one case in $work/CASE.
run() {
  local c=$1 mode=$2 before=$fail
  fail=0
  rm -rf "$work/$c"; cp -r "$here/../site/unrouted" "$work/$c"
  # A template: the build stages a copy of the app in .boink/app/ (a build with no template does not).
  cp "$here/../comment_text/Comments.boink" "$work/$c/"
  local d=$work/$c
  case $mode in
    rel) local app=app.roc cwd=$d ;;
    abs) local app=$d/app.roc cwd=$work ;;
    other) local app=$c/app.roc cwd=$work ;;
    *) local app=app.roc cwd=$d ;;
  esac
  printf 'p{}' > "$d/www/probe.css"
  build "$c" "$app" "$cwd" WASM=one || { bad "$c: first build"; return; }
  want_there "$c" "$d/dist/probe.css"
  [ "$(wasms "$d")" = 1 ] || bad "$c: one wasm after the first build"
  printf 'mine' > "$d/dist/mine.txt"
  printf 'outside' > "$d/outside.txt"
  mkdir -p "$d/dist/mine_dir"; printf 'mine' > "$d/dist/mine_dir/x.txt"
  rm "$d/www/probe.css"
  case $mode in
    fail) ROC_FAIL=1 build "$c" "$app" "$cwd" WASM=two && bad "$c: the failing build passed" ;;
    dev) mkdir -p "$d/.boink/app/web"; "$boink" site --dev="$d/.boink/app/web" --roc="$roc" --wasm="$d/.boink/app/site-build/app.wasm" "$d/app.roc" > /dev/null 2>&1 ;;
  esac
  # Lines that must delete nothing.
  printf '../outside.txt\n/%s\nmine_dir/../mine.txt\n' "$d/outside.txt" >> "$d/.boink/app/site-manifest"
  build "$c" "$app" "$cwd" WASM=two || { bad "$c: second build"; return; }
  want_gone "$c" "$d/dist/probe.css"
  [ "$(wasms "$d")" = 1 ] || bad "$c: one wasm after the second build, not $(wasms "$d")"
  want_there "$c" "$d/dist/mine.txt"
  want_there "$c" "$d/dist/mine_dir/x.txt"
  want_there "$c" "$d/outside.txt"
  want_there "$c" "$d/dist/index.html"
  if [ $fail = 0 ]; then echo "ok   site_rebuild $c ($mode)"; fi
  fail=$((fail + before))
}
for m in rel abs other fail dev; do run "c_$m" $m; done
exit $fail
