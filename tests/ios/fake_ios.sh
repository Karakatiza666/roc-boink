#!/usr/bin/env bash
# A fake scripts/ios.sh for `zig build dev-ios` (scripts/dev-ios.sh, through IOS_SH=):
#   live-host sim                  recorded only
#   link sim APP_A OUT.app --bundle-id dev.boink.host --name NAME [--scheme SCHEME]
#                                  as the real one: a copy of APP_A (arm64mac) is marked with
#                                  `$BOINK ios-retag sim`. OUT.app/NAME is the app of FAKE_APP built
#                                  again for x64glibc with $BOINK and linked with the Linux test
#                                  host FAKE_HOST_A
# A call or an archive that boink must not give goes to FAKE_SIM_DIR/violations.
set -eu
echo "ios.sh $*" >>"$FAKE_SIM_DIR/calls"
violation() { echo "$1" >>"$FAKE_SIM_DIR/violations"; echo "fake ios.sh: $1" >&2; exit 1; }
case "$*" in
"live-host sim") exit 0 ;;
esac
{ [ $# -eq 8 ] || { [ $# -eq 10 ] && [ "$9" = --scheme ]; }; } && [ "$1 $2" = "link sim" ] && [ "$5 $6 $7" = "--bundle-id dev.boink.host --name" ] || violation "unknown call: ios.sh $*"
a=$3 out=$4 name=$8
[ -n "${BOINK:-}" ] && [ -x "$BOINK" ] || violation "no BOINK for ios.sh"
cp "$a" "$FAKE_SIM_DIR/retag.a"
"$BOINK" ios-retag sim "$FAKE_SIM_DIR/retag.a" || violation "boink ios-retag refuses the archive (it must be the arm64mac archive of the app)"
case $out in *.app) ;; *) violation "link output is no .app: $out" ;; esac
mkdir -p "$out"
"$BOINK" build --roc="$FAKE_ROC" --no-cache -j1 --target=x64glibc --opt=dev --dev-keep --output="$out.a" "$FAKE_APP" >"$FAKE_SIM_DIR/link.log" 2>&1 ||
	{ cat "$FAKE_SIM_DIR/link.log" >&2; exit 1; }
"$FAKE_ZIG" cc -target x86_64-linux-gnu -o "$out/$name" "$FAKE_HOST_A" "$out.a"
rm -f "$out.a"
