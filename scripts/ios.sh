#!/usr/bin/env bash
# The iOS replay app in Apple's simulator (docs/MOBILE_ANIMATION_DESIGN.md 9, 10.1). Runs on macOS with Xcode; .github/workflows/ios.yml calls it.
#   scripts/ios.sh lib                    zig-out/anim/ios-simulator-arm64/libboink_anim.a, the shared parser (zig build anim-test)
#   scripts/ios.sh app [SOURCES [APP]]    swiftc builds APP (default .tmp/ios/BoinkReplay.app) from SOURCES (default platforms/ios/host): no Xcode project
#   scripts/ios.sh test oldest|newest OUT boots an iPhone on that runtime, plays every case, checks them with tests/ios/check.py
#   scripts/ios.sh mutants OUT            on the booted simulator: each mutant of tests/ios/app_mutants.py must fail
# Build files: .tmp/ios. Environment: IOS_MIN (default 17.0), DEVELOPER_DIR.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK=.tmp/ios
BUNDLE=boink.ios.replay
LIB=zig-out/anim/ios-simulator-arm64/libboink_anim.a
mkdir -p "$WORK"

# macOS has no `timeout`.
limit() { perl -e 'alarm shift; exec @ARGV or exit 127' "$@"; }

lib() { tools/zig/zig build anim-test --summary all; }

app() {
	local src=${1:-platforms/ios/host} app=${2:-$WORK/BoinkReplay.app} n
	rm -rf "$app"
	mkdir -p "$app/cases"
	xcrun --sdk iphonesimulator swiftc -target "arm64-apple-ios${IOS_MIN:-17.0}-simulator" -swift-version 5 -O -parse-as-library -module-name BoinkReplay \
		-module-cache-path "$WORK/modules" -import-objc-header hostlib/anim/boink_anim.h "$src"/Core/*.swift "$src"/App/*.swift "$LIB" -o "$app/BoinkReplay"
	# The launch screen and the icon: Assets.xcassets compiled to Assets.car (and the icon files); actool writes the CFBundleIcons keys to a partial plist.
	xcrun actool "$src/App/Assets.xcassets" --compile "$app" --platform iphonesimulator --minimum-deployment-target "${IOS_MIN:-17.0}" \
		--app-icon AppIcon --target-device iphone --output-partial-info-plist "$WORK/assets-partial.plist" >/dev/null
	cp "$src/App/Info.plist" "$app/Info.plist"
	/usr/libexec/PlistBuddy -c "Merge $WORK/assets-partial.plist" "$app/Info.plist"
	python3 -I tests/ios/cases.py "$app/cases"
	# The recordings of real apps. `motion` is played when it is there.
	for n in fade motion; do
		[ -d "tests/mobile/parity/$n" ] || continue
		mkdir "$app/cases/$n"
		cp "tests/mobile/parity/$n/"{turns.bin,intents.txt,state.jsonl} "$app/cases/$n/"
		if [ -f "tests/ios/$n.gaps" ]; then cp "tests/ios/$n.gaps" "$app/cases/$n/gaps"; fi
	done
	codesign --force --sign - "$app"
}

# play OUT MODE CASES ARGS...: one launch of the app; its traces go to OUT/MODE.
play() {
	local out=$1 mode=$2 cases=$3 data
	shift 3
	limit 240 xcrun simctl launch --console-pty --terminate-running-process booted "$BUNDLE" --cases "$cases" "$@" >"$out/$mode.console" 2>&1 || true
	grep -q '^DONE' "$out/$mode.console" || { echo "ios: $mode did not end"; tail -20 "$out/$mode.console"; }
	mkdir -p "$out/traces/$mode"
	data=$(xcrun simctl get_app_container booted "$BUNDLE" data)
	cp "$data/Documents/trace/"* "$out/traces/$mode/"
	rm -rf "$data/Documents/trace"
}

names() { (cd "$WORK/BoinkReplay.app/cases" && ls | grep -v '^slow$' | paste -sd, -); }

boot() {
	local udid
	udid=$(xcrun simctl list -j devices available | python3 -I tests/ios/device.py "$1")
	xcrun simctl shutdown all
	xcrun simctl boot "$udid"
	limit 600 xcrun simctl bootstatus "$udid" -b | tail -1
}

system_motion() {
	xcrun simctl spawn booted defaults write com.apple.Accessibility ReduceMotionEnabled -bool "$1"
	xcrun simctl spawn booted notifyutil -p com.apple.accessibility.reduce.motion.status
}

run() {
	local out=$2 fail=0 pid i
	mkdir -p "$out/shots"
	echo "== $1, $SECONDS s"
	boot "$1"
	echo "== booted, $SECONDS s"
	xcrun simctl install booted "$WORK/BoinkReplay.app"
	# The first launch on a new simulator is slow and can hang: it is not measured, and it may fail.
	play "$out" warm enter --motion full || true
	rm -rf "$out/traces/warm"
	play "$out" full "$(names)" --motion full
	# Three plays of one batch, in new processes: an order that changes from run to run must not matter.
	for i in 1 2 3 4; do play "$out" "again$i" one_turn --motion full; done
	i=0
	play "$out" reduced enter,reduced,stagger --motion reduced
	system_motion true
	play "$out" system enter,reduced
	system_motion false
	echo "== played, $SECONDS s"
	# The first screenshot of a simulator takes seconds.
	xcrun simctl io booted screenshot --type=bmp "$WORK/first.bmp" >/dev/null 2>&1 || true
	play "$out" shot slow --motion full &
	pid=$!
	while kill -0 $pid 2>/dev/null && [ $i -lt 40 ]; do
		if grep -q 'CASE slow' "$out/shot.console" 2>/dev/null && ! grep -q 'CASE slow played' "$out/shot.console"; then
			i=$((i + 1))
			xcrun simctl io booted screenshot --type=bmp "$out/shots/$(printf %02d $i).bmp" >/dev/null 2>&1 || true
		else
			sleep 0.1
		fi
	done
	wait $pid || true
	python3 -I tests/ios/shot.py "$out"/shots/*.bmp | tee "$out/shot.txt" || fail=1
	for i in "$out"/shots/*.bmp; do sips -s format png -Z 900 "$i" --out "${i%.bmp}.png" >/dev/null; done
	rm -f "$out"/shots/*.bmp
	python3 -I tests/ios/check.py "$out/traces" --md "$out/result.md" || fail=1
	echo "== checked, $SECONDS s"
	return $fail
}

case "${1:-}" in
lib) lib ;;
app) shift; app "$@" ;;
test) run "$2" "$3" ;;
mutants) python3 -I tests/ios/app_mutants.py "$2" ;;
play) shift; play "$@" ;;
*) sed -n '2,8p' "$0" >&2; exit 2 ;;
esac
