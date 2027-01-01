#!/usr/bin/env bash
# The first `boink build` of a DVUI app with a GPU canvas and a template: boink builds it again on
# gpu.roc with a second boink (zig/boink/src/dvuigpu.zig), which stages the same app. The program
# gets wgpu-native and the licenses beside it. The `roc` is a stand-in that writes a program.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$1 work=$3
rm -rf "$work"
mkdir -p "$work/bin" "$work/app" "$work/out" "$work/platforms/dvui/gpu/x64glibc"
work=$(cd "$work" && pwd)
pf=$work/platforms/dvui
fail=0
bad() { printf 'FAIL %s\n' "$*"; fail=1; }

cat > "$work/bin/roc" <<'SH2'
#!/bin/sh
case ${1-} in build) ;; *) exit 0 ;; esac
echo build >> "$LOG"
for a in "$@"; do case $a in --output=*) out=${a#--output=} ;; esac; done
printf 'program boink:core.GpuDevice.open!' > "$out"
echo "0 errors and 0 warnings found in 1 ms"
SH2
chmod +x "$work/bin/roc"
export LOG=$work/log
echo 'platform "" requires {} exposes [] packages {} provides {}' | tee "$pf/main.roc" > "$pf/gpu.roc"
echo library > "$pf/gpu/x64glibc/libwgpu_native.so"
echo crates > "$pf/gpu/wgpu-native.md"
echo own > "$pf/NOTICES.md"
cp tests/boink/target_dvui_gpu/*.boink "$work/app/"
sed "s#\.\./\.\./\.\./platforms#../platforms#; s#\.\./\.\./\.\./packages#$PWD/packages#" tests/boink/target_dvui_gpu/app.roc > "$work/app/app.roc"

# Twice: the second build goes to gpu.roc at once.
for want in 2 1; do
	: > "$LOG"
	got=$(cd "$work/app" && timeout 60 "$boink" build --roc="$work/bin/roc" --target=x64glibc --output="$work/out/app" app.roc 2>&1)
	status=$?
	[ $status = 0 ] || bad "exit $status: $got"
	n=$(grep -c build "$LOG")
	[ "$n" = $want ] || bad "$n builds, want $want"
	got=$(cd "$work/out" && find . -type f | LC_ALL=C sort | tr '\n' ' ')
	[ "$got" = "./app ./libwgpu_native.so ./licenses/boink.md ./licenses/wgpu-native.md " ] || bad "beside the program: $got"
done
exit $fail
