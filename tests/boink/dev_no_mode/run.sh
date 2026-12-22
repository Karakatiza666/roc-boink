#!/usr/bin/env bash
# DV1, D3: `boink dev` with a desktop `--host` that is not the app's platform (by a path or by a
# release URL) stops with exit 2 and names the platform the host needs; it builds nothing and
# starts no server. (Every platform has dev mode: web, Blitz, macOS, DVUI, Android and iOS.)
# Usage: run.sh <boink> <roc> <work dir>.
set -u
boink=$1 work=$3
# The release URLs of this version (build.zig.zon); only the file name decides the platform.
version=$(cd "$(dirname "$0")/../../.." && scripts/zon-version.sh) || exit 1
rm -rf "$work"
mkdir -p "$work"
fail=0
check() { # NAME PLATFORM-LINE OPTION
	local f=$work/$1.roc got status h=${3#--host=}
	printf 'app [Model, main] {\n\tpf: platform "%s",\n}\n\nmain = {}\n' "$2" > "$f"
	got=$(cd "$work" && timeout 20 "$boink" dev "$3" --max-seconds=1 "$1.roc" 2>&1)
	status=$?
	[ $status -eq 2 ] || { echo "$1 $3: exit $status, want 2"; fail=1; }
	want="boink dev: --host=$h needs an app on platforms/$h/main.roc"
	[ "$got" = "$want" ] || { printf '%s %s: got\n%s\nwant\n%s\n' "$1" "$3" "$got" "$want"; fail=1; }
	[ ! -e "$work/.boink" ] || { echo "$1 $3: boink dev made .boink/"; fail=1; rm -rf "$work/.boink"; }
}
check dvui_blitz ../../platforms/dvui/main.roc --host=blitz
check dvui_url_macos https://github.com/Karakatiza666/roc-boink/releases/download/$version/roc-boink-dvui-platform-8vNncThTCkyHU5F8PNVx9Z5mevMZyPGcy4Fe8e5mmzkf.tar.zst --host=macos
check macos_blitz ../../platforms/macos/main.roc --host=blitz
check macos_dvui ../../platforms/macos/main.roc --host=dvui
check macos_android ../../platforms/macos/main.roc --host=android
check android_ios ../../platforms/android/main.roc --host=ios
check web_android ../../platforms/web/main.roc --host=android
exit $fail
