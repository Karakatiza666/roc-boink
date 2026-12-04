#!/usr/bin/env bash
# usage: ./run.sh path/to/roc [seconds] [opt]   (opt: size, the default, dev or speed)
# Builds main.roc for wasm32. platform/targets/wasm32/host.wasm is an empty
# relocatable wasm object (zig build-obj -target wasm32-freestanding platform/host.zig); it is
# written here from base64 so that no zig is needed.
R=$(realpath "$1"); T=${2:-120}; O=${3:-size}; cd "$(dirname "$0")" || exit 2
mkdir -p platform/targets/wasm32
echo 'AGFzbQEAAAABhICAgAABYAAAArqAgIAAAgNlbnYPX19saW5lYXJfbWVtb3J5AgAAA2VudhlfX2luZGlyZWN0X2Z1bmN0aW9uX3RhYmxlAXAAAAOCgICAAAEACoSAgIAAAQIACwCjgICAAAdsaW5raW5nAgiUgICAAAIAAAALaG9zdF91bnVzZWQFkAEAAIaBgIAAD3RhcmdldF9mZWF0dXJlcwcrD2J1bGstbWVtb3J5LW9wdCsWY2FsbC1pbmRpcmVjdC1vdmVybG9uZysOZXh0ZW5kZWQtY29uc3QrCm11bHRpdmFsdWUrD211dGFibGUtZ2xvYmFscysTbm9udHJhcHBpbmctZnB0b2ludCsIc2lnbi1leHQ=' | base64 -d > platform/targets/wasm32/host.wasm
"$R" version
start=$(date +%s)
timeout "$T" "$R" build -j1 --no-cache --opt="$O" --target=wasm32 --output=out.wasm main.roc
rc=$?
echo "exit $rc after $(($(date +%s) - start)) s$([ $rc -eq 124 ] && echo " (killed by timeout)")"
