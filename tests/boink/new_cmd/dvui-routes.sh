#!/usr/bin/env bash
# `dvui-tpl`: the app of `boink new --routes --platform=dvui` with local paths builds, links with
# the headless host and runs dvui-routes.txt. Usage: dvui-routes.sh BOINK ROC TARGET ZIG HOST_OBJ WORK
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
abs() { case $1 in /*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
boink=$(abs "$1") roc=$(abs "$2") target=$3 zig=$4 host=$(abs "$5") work=$(abs "$6")
rm -rf "$work"; mkdir -p "$work"
rel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$work/app/src")
printf 'roc-boink-dvui-platform %s\nroc-boink-core %s\nroc-boink-dvui %s\n' "$rel/platforms/dvui/main.roc" "$rel/packages/core/main.roc" "$rel/packages/dvui/main.roc" > "$work/local.txt"
timeout 20 "$boink" new "$work/app" --routes --platform=dvui --urls="$work/local.txt"
(cd "$work/app" && timeout 400 "$boink" build --roc="$roc" --no-cache -j1 --target="$target" --opt=speed --output="$work/app.a" src/app.roc)
"$zig" cc -o "$work/routed" "$host" "$work/app.a"
echo "[dvui-tpl] new --routes"
timeout 60 "$work/routed" --boink-test "$here/dvui-routes.txt"
