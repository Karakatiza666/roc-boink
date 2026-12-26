#!/usr/bin/env bash
# usage: ./run.sh path/to/roc   (prints 1 when right, 105 when wrong)
set -e
R=$(realpath "$1"); cd "$(dirname "$0")"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cc -c host.c -o "$T/host.o"
"$R" build --opt=dev --specialize=yes --output="$T/app.a" main.roc
cc "$T/host.o" "$T/app.a" -o "$T/app"
"$T/app"
