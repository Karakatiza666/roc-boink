#!/usr/bin/env bash
# `boink build` of a DVUI template app that uses core GpuDevice builds twice: in this process,
# then as a second `boink build` on `gpu.roc`. The second stages the same app, so the first
# must give up its stage lock. The platform here is a copy of platforms/dvui whose gpu.roc is
# main.roc, with placeholder wgpu-native files; the app holds the GpuDevice mark as text.
# Usage: run.sh <boink> <roc> <work dir> (from the repo root).
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
case $boink in /*) ;; *) boink=$PWD/$boink ;; esac
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
rm -rf "$work"
mkdir -p "$work/root/platforms/dvui" "$work/root/packages" "$work/app"
work=$(cd "$work" && pwd)
cp -r "$root/packages/core" "$root/packages/dvui" "$work/root/packages/"
cp "$root"/platforms/dvui/*.roc "$work/root/platforms/dvui/"
pf=$work/root/platforms/dvui
cp "$pf/main.roc" "$pf/gpu.roc"
mkdir -p "$pf/gpu/x64glibc"
echo w >"$pf/gpu/x64glibc/libwgpu_native.so"
echo n >"$pf/gpu/wgpu-native.md"
cp "$root/examples/dvui/counter/Counter.boink" "$work/app/"
sed -i 's#>-</button>#>boink:core.GpuDevice.open! placeholder</button>#' "$work/app/Counter.boink"
sed 's#"\.\./\.\./\.\./#"../root/#' "$root/examples/dvui/counter/app.roc" >"$work/app/app.roc"

(cd "$work/app" && timeout 500 "$boink" build --roc="$roc" --opt=dev --target=x64glibc --output=counter.a app.roc) >"$work/build.out" 2>&1
rc=$?
if [ $rc = 0 ] && grep -q "uses core GpuDevice: wgpu-native is beside it" "$work/build.out" && [ -f "$work/app/libwgpu_native.so" ]; then
	echo "PASS dvui_gpu_lock: the GPU build ran"
	exit 0
fi
tail -20 "$work/build.out"
echo "FAIL dvui_gpu_lock: rc $rc (124: the second build waited for the stage lock)"
exit 1
