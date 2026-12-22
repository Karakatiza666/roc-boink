#!/usr/bin/env bash
# MD3: `boink dev --host=android|ios` with no device to run on: a fake adb and a fake xcrun
# (ADB=, XCRUN=). Each case stops with exit 2 and exactly one message (docs/MOBILE_DEV_DESIGN.md 4),
# and builds nothing (no .boink/).
# Usage: run.sh <boink> <roc> <work dir>.
set -u
boink=$1 work=$3
rm -rf "$work"
mkdir -p "$work"
fail=0
cat > "$work/adb" <<'SH'
#!/bin/sh
# FAKE_DEVICES: the lines of `adb devices` after its head; FAKE_ABI: ro.product.cpu.abi.
case $1 in
devices) printf 'List of devices attached\n%b\n' "${FAKE_DEVICES:-}" ;;
-s) shift 2; [ "$*" = "shell getprop ro.product.cpu.abi" ] && echo "${FAKE_ABI:-x86_64}" ;;
esac
exit 0
SH
cat > "$work/xcrun" <<'SH'
#!/bin/sh
# No booted simulator; one runtime with an iPad and an iPhone.
case "$*" in
"simctl list -j devices booted") echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-18-2":[]}}' ;;
"simctl list -j devices available") echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-18-2":[{"udid":"B","name":"iPad Air","state":"Shutdown","isAvailable":true},{"udid":"C","name":"iPhone 16","state":"Shutdown","isAvailable":true}]}}' ;;
esac
SH
chmod +x "$work/adb" "$work/xcrun"
printf 'app [Model, main] {\n\tpf: platform "../../platforms/android/main.roc",\n}\n\nmain = {}\n' > "$work/droid.roc"
printf 'app [Model, main] {\n\tpf: platform "../../platforms/ios/main.roc",\n}\n\nmain = {}\n' > "$work/phone.roc"
printf 'app [Model, main] {\n\tpf: platform "../../platforms/web/main.roc",\n}\n\nmain = {}\n' > "$work/page.roc"
check() { # NAME WANT ENV... -- ARGS...
	local name=$1 want=$2 got status
	shift 2
	local envs=()
	while [ "$1" != -- ]; do envs+=("$1"); shift; done
	shift
	got=$(cd "$work" && env "${envs[@]}" timeout 20 "$boink" dev --max-seconds=1 "$@" 2>&1)
	status=$?
	[ $status -eq 2 ] || { echo "$name: exit $status, want 2"; fail=1; }
	[ "$got" = "$want" ] || { printf '%s: got\n%s\nwant\n%s\n' "$name" "$got" "$want"; fail=1; }
	[ ! -e "$work/.boink" ] || { echo "$name: boink dev made .boink/"; fail=1; rm -rf "$work/.boink"; }
}
check no_adb "boink dev: cannot run adb ($work/none/adb): set ADB or ANDROID_HOME" ADB="$work/none/adb" -- droid.roc
check home_adb "boink dev: cannot run adb ($work/sdk/platform-tools/adb): set ADB or ANDROID_HOME" -u ADB ANDROID_HOME="$work/sdk" -- --host=android droid.roc
check no_device "boink dev: no Android device or emulator (adb devices is empty): start an emulator (emulator -avd NAME) or connect a phone with USB debugging" -u ANDROID_SERIAL ADB="$work/adb" -- droid.roc
check two "boink dev: 2 Android devices (emulator-5554, 38301FDJG007NB): give --device=SERIAL" -u ANDROID_SERIAL ADB="$work/adb" 'FAKE_DEVICES=emulator-5554\tdevice\n38301FDJG007NB\tdevice' -- droid.roc
check offline "boink dev: emulator-5554 is offline (adb devices)" ADB="$work/adb" 'FAKE_DEVICES=emulator-5554\toffline\n38301FDJG007NB\tdevice' -- --device=emulator-5554 droid.roc
check unauthorized "boink dev: 38301FDJG007NB is unauthorized: accept the USB debugging prompt on the phone" ADB="$work/adb" ANDROID_SERIAL=38301FDJG007NB 'FAKE_DEVICES=emulator-5554\tdevice\n38301FDJG007NB\tunauthorized' -- droid.roc
check missing "boink dev: no Android device R5 (emulator-5554)" ADB="$work/adb" 'FAKE_DEVICES=emulator-5554\tdevice' -- --device=R5 droid.roc
check abi "boink dev: emulator-5554 is x86; boink dev runs arm64-v8a and x86_64 devices" -u ANDROID_SERIAL ADB="$work/adb" 'FAKE_DEVICES=emulator-5554\tdevice' FAKE_ABI=x86 -- droid.roc
check device_web "usage: boink dev [--host=web|blitz|macos|dvui|android|ios] [--device=ID] [--port=N] [--poll-ms=N] [--max-seconds=N] [--max-builds=N] [--server=dev.mjs] [--no-host-build] [boink build options] app.roc [-- app arguments]" -- --device=R5 page.roc
check no_sim 'boink dev: no booted iOS simulator: xcrun simctl boot "iPhone 16"' XCRUN="$work/xcrun" -- phone.roc
if [ "$(uname)" != Darwin ]; then
	check ios_off_mac "boink dev: --host=ios needs macOS with Xcode (xcrun simctl)" -u XCRUN -- --host=ios phone.roc
fi
exit $fail
