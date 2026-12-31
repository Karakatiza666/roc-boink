#!/usr/bin/env bash
# `boink build --headless` (stage.zig `headless`): a DVUI app on the headless platform of its
# bundle. roc is a stand-in that writes its arguments, and roc's cache a directory of the test
# with the bundle in it, so nothing is downloaded or built. Cases: the DVUI URL gets
# `--replace-dep <URL> <cache>/<hash>/headless/main.roc`; a path platform with headless/main.roc
# beside it gets that file; a bundle without headless/, a Blitz URL and a path platform without
# one fail with the reason and run no roc build; the user's own --replace-dep wins; without
# --headless nothing is replaced.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 work=$3
. "$(dirname "$0")/../url_platform.sh"
rm -rf "$work"
mkdir -p "$work/bin" "$work/cache"
cat > "$work/bin/roc" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$ROC_LOG"
echo "0 errors and 0 warnings found in 1 ms"
SH
chmod +x "$work/bin/roc"
dvui=$(bundle_url dvui-platform)
pkg=$work/cache/roc/packages/$hash
mkdir -p "$pkg/headless"
: > "$pkg/main.roc"
: > "$pkg/headless/main.roc"
# build CASE URL_OR_PATH [FLAGS]: boink build of an app naming that platform; the exit code in
# $work/CASE/rc, roc's arguments in $work/CASE/roc.log, boink's messages in $work/CASE/err.
build() {
	local c=$1 pf=$2
	shift 2
	url_app "$work/$c" "$pf"
	(cd "$work/$c" && ROC_LOG="$work/$c/roc.log" XDG_CACHE_HOME="$work/cache" timeout 20 "$boink" build --roc="$work/bin/roc" "$@" app.roc > /dev/null 2> "$work/$c/err")
	echo $? > "$work/$c/rc"
	touch "$work/$c/roc.log"
}
want_dep() { # CASE OLD NEW
	if grep -qF -- "--replace-dep $2 $3 " "$work/$1/roc.log" && [ "$(cat "$work/$1/rc")" = 0 ]; then
		echo "ok   $1: --replace-dep $2 $3"
	else
		echo "FAIL $1: no --replace-dep $2 $3 (rc $(cat "$work/$1/rc"))"
		cat "$work/$1/roc.log" "$work/$1/err"
		fail=1
	fi
}
want_fail() { # CASE TEXT
	if [ "$(cat "$work/$1/rc")" = 1 ] && grep -qF -- "$2" "$work/$1/err" && ! grep -q 'build' "$work/$1/roc.log"; then
		echo "ok   $1: fails with: $2"
	else
		echo "FAIL $1: rc $(cat "$work/$1/rc"), want 1 with $2 and no roc build"
		cat "$work/$1/roc.log" "$work/$1/err"
		fail=1
	fi
}
build url "$dvui" --headless
want_dep url "$dvui" "$pkg/headless/main.roc"
mkdir -p "$work/pf/headless"
: > "$work/pf/main.roc"
: > "$work/pf/headless/main.roc"
build path ../pf/main.roc --headless
want_dep path "$work/pf/main.roc" "$work/pf/headless/main.roc"
build blitz "$(bundle_url blitz)" --headless
want_fail blitz "only the DVUI platform (roc-boink-dvui-platform) has a headless platform"
mkdir -p "$work/bare"
: > "$work/bare/main.roc"
build bare ../bare/main.roc --headless
want_fail bare "has no headless platform beside it"
rm -r "$pkg/headless"
build nohl "$dvui" --headless
want_fail nohl "has no headless/main.roc"
mkdir -p "$pkg/headless"
: > "$pkg/headless/main.roc"
build own "$dvui" --headless --replace-dep "$dvui" /x/main.roc
if [ "$(grep -o -- '--replace-dep' "$work/own/roc.log" | wc -l)" = 1 ] && grep -qF -- "--replace-dep $dvui /x/main.roc" "$work/own/roc.log"; then
	echo "ok   own: the user's --replace-dep alone"
else
	echo "FAIL own: $(cat "$work/own/roc.log")"
	fail=1
fi
build plain "$dvui"
if grep -q 'build' "$work/plain/roc.log" && ! grep -q -- '--replace-dep' "$work/plain/roc.log"; then
	echo "ok   plain: no --headless, no replacement"
else
	echo "FAIL plain: $(cat "$work/plain/roc.log")"
	fail=1
fi
exit $fail
