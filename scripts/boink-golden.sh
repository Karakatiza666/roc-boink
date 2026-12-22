#!/usr/bin/env bash
# Writes the outputs of the cases of tests/boink again: what scripts/boink-test.sh compares
# (docs/SCRIPT_MODULE_DESIGN.md 12, PU4). Usage, from the repo root:
#   scripts/boink-golden.sh [--boink=<boink>] [--roc=<roc>] [CASE ...]
# Defaults: zig-out/bin/boink, tools/roc/roc, every case. For each case:
#   Foo.roc and Foo.roc.map of each Foo.boink (`boink emit --out=.`, with Foo.args), and
#   Foo.explain.txt and Foo.explain.json when the case has them;
#   messages.txt: boink's messages on the (one) .boink;
#   report.txt: `boink check app.roc` in a copy of the case;
#   a route tree (routes/): the files of `boink emit --app=app.roc --out=...`, or messages.txt.
# A run.sh case has no outputs. A file is written only when its text changes, and a link
# writes its target one time (two cases that give it two texts: CONFLICT). An unchanged tree
# stays unchanged. Works in .tmp/boink-golden/.
set -u
boink=zig-out/bin/boink
roc=tools/roc/roc
cases=()
for x in "$@"; do
  case $x in
    --boink=*) boink=${x#--boink=} ;;
    --roc=*) roc=${x#--roc=} ;;
    -*) echo "usage: scripts/boink-golden.sh [--boink=<boink>] [--roc=<roc>] [CASE ...]" >&2; exit 2 ;;
    *) cases+=("tests/boink/${x#tests/boink/}") ;;
  esac
done
boink=$(cd "$(dirname "$boink")" && pwd)/$(basename "$boink")
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
. scripts/roc-env.sh
work=$root/.tmp/boink-golden
rm -rf "$work"
mkdir -p "$work"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
[ ${#cases[@]} -gt 0 ] || cases=(tests/boink/*/)
fail=0
declare -A put_sum
# put FILE NEW: FILE gets the text of the file NEW, when it differs.
put() {
  local f=$1 new=$2 real sum
  real=$(realpath -m "$f")
  sum=$(sha256sum < "$new")
  if [ -n "${put_sum[$real]:-}" ] && [ "${put_sum[$real]}" != "$sum" ]; then
    echo "CONFLICT $f: another case gives $real another text"; fail=1; return
  fi
  put_sum[$real]=$sum
  if [ -e "$f" ] && cmp -s "$new" "$f"; then return; fi
  cat "$new" > "$f"
  echo "wrote $f"
}
# put_text FILE TEXT: as boink-test.sh compares, which ignores the line ends at the end: the
# text keeps the number of them that FILE has (one for a new file); "" is an empty file.
put_text() {
  local tmp=$work/.text n=1
  if [ -e "$1" ] && [ "$(cat "$1")" = "$2" ]; then put_sum[$(realpath -m "$1")]=$(sha256sum < "$1"); return; fi
  [ -s "$1" ] && n=$(tail -c 64 "$1" | od -An -v -tx1 | tr -s ' \n' '\n' | grep . | tac | awk '$1 == "0a" { c++; next } { exit } END { print c + 0 }')
  [ "$n" -ge 1 ] || n=1
  if [ -z "$2" ]; then : > "$tmp"; else { printf '%s' "$2"; printf '\n%.0s' $(seq "$n"); } > "$tmp"; fi
  put "$1" "$tmp"
}
for case in "${cases[@]}"; do
  case=${case%/}/
  name=$(basename "$case")
  [ -d "$case" ] || { echo "FAIL $name: no such case"; fail=1; continue; }
  [ -f "${case}run.sh" ] && continue
  if [ -d "${case}routes" ]; then
    rm -rf "$work/$name"; cp -rL "$case" "$work/$name"; rm -f "$work/$name"/*.roc.map "$work/$name"/Route.roc "$work/$name"/Routes*.roc "$work/$name"/Routes.boink
    mapfile -t rfiles < <(cd "$work/$name" && find routes -name '*.boink' | LC_ALL=C sort)
    emit=(timeout 300 "$boink" emit --app=app.roc --roc="$roc" --out=out Route Routes "${rfiles[@]}")
    if [ -f "${case}messages.txt" ]; then
      got=$(cd "$work/$name" && "${emit[@]}" 2>&1 >/dev/null)
      put_text "${case}messages.txt" "$got"
      continue
    fi
    if ! (cd "$work/$name" && "${emit[@]}"); then echo "FAIL $name: boink failed on the route tree"; fail=1; continue; fi
    for f in "$work/$name"/out/*; do put "${case}$(basename "$f")" "$f"; done
    # An output that boink no longer makes goes.
    for f in "$case"*.roc "$case"*.roc.map "$case"Routes.boink; do
      [ -e "$f" ] || continue
      b=$(basename "$f"); case $b in app.roc | Build.roc) continue ;; esac
      [ -e "$work/$name/out/$b" ] || { rm -f "$f"; echo "removed $f"; }
    done
    continue
  fi
  tpl=$(ls "$case"*.boink 2>/dev/null | head -1)
  if [ -z "$tpl" ]; then echo "FAIL $name: no .boink"; fail=1; continue; fi
  base=$(basename "$tpl" .boink)
  rm -rf "$work/$name"; mkdir -p "$work/$name"
  cp -L "$case"*.boink "$work/$name/"
  if [ -f "${case}report.txt" ]; then
    # The copy is as deep as the case, so the app header's paths hold.
    cp -L "$case"* "$work/$name/"
    got=$(cd "$work/$name" && timeout 300 "$boink" check --roc="$roc" app.roc 2>&1)
    put_text "${case}report.txt" "$got"
  elif [ -f "${case}messages.txt" ]; then
    args=(); [ -f "${case}$base.args" ] && mapfile -t args < "${case}$base.args"
    got=$(cd "$work/$name" && timeout 20 "$boink" emit "${args[@]}" "$base.boink" 2>&1 >/dev/null)
    put_text "${case}messages.txt" "$got"
  else
    for one in "$case"*.boink; do
      b=$(basename "$one" .boink)
      args=(); [ -f "${case}$b.args" ] && mapfile -t args < "${case}$b.args"
      if ! (cd "$work/$name" && timeout 20 "$boink" emit "${args[@]}" --out=. "$b.boink"); then echo "FAIL $name: boink failed on $b.boink"; fail=1; continue; fi
      for f in "$b.roc" "$b.roc.map"; do put "${case}$f" "$work/$name/$f"; done
      for kind in txt json; do
        [ -f "${case}$b.explain.$kind" ] || continue
        flag=; [ $kind = json ] && flag=--json
        if (cd "$work/$name" && timeout 20 "$boink" explain $flag "${args[@]}" "$b.boink") > "$work/$name/$b.explain.$kind"; then
          put "${case}$b.explain.$kind" "$work/$name/$b.explain.$kind"
        else
          echo "FAIL $name: boink explain of $b.boink"; fail=1
        fi
      done
    done
  fi
done
exit $fail
