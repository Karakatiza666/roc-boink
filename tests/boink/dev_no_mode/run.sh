#!/usr/bin/env bash
# DV1: `boink dev` on a DVUI app (by a path or by a release URL) stops with exit 2 and says
# that the platform has no dev mode, also with --host=blitz; it builds nothing and starts no
# server. A macOS app with --host=blitz stops with exit 2 too (the host names another
# platform). Usage: run.sh <boink> <roc> <work dir>.
set -u
boink=$1 work=$3
# The release URLs of this version (build.zig.zon); only the file name decides the platform.
version=$(cd "$(dirname "$0")/../../.." && scripts/zon-version.sh) || exit 1
rm -rf "$work"
mkdir -p "$work"
fail=0
check() { # NAME PLATFORM-LINE WANT-PLATFORM [OPTION]
	local f=$work/$1.roc got status
	printf 'app [Model, main] {\n\tpf: platform "%s",\n}\n\nmain = {}\n' "$2" > "$f"
	got=$(cd "$work" && timeout 20 "$boink" dev ${4:-} --max-seconds=1 "$1.roc" 2>&1)
	status=$?
	[ $status -eq 2 ] || { echo "$1 ${4:-}: exit $status, want 2"; fail=1; }
	if [ "$3" = - ]; then
		want="boink dev: --host=${4#--host=} needs an app on platforms/${4#--host=}/main.roc"
	else
		want="boink dev: the $3 platform has no dev mode (dev mode is on web, Blitz and macOS); build and run the app with \`boink build $1.roc\`"
	fi
	[ "$got" = "$want" ] || { printf '%s %s: got\n%s\nwant\n%s\n' "$1" "${4:-}" "$got" "$want"; fail=1; }
	[ ! -e "$work/.boink" ] || { echo "$1 ${4:-}: boink dev made .boink/"; fail=1; rm -rf "$work/.boink"; }
}
check dvui_path ../../platforms/dvui/main.roc dvui
check dvui_url https://github.com/Karakatiza666/roc-boink/releases/download/$version/roc-boink-dvui-platform-8vNncThTCkyHU5F8PNVx9Z5mevMZyPGcy4Fe8e5mmzkf.tar.zst dvui
check dvui_blitz ../../platforms/dvui/main.roc dvui --host=blitz
check macos_blitz ../../platforms/macos/main.roc - --host=blitz
exit $fail
