#!/usr/bin/env bash
# The navigation probe on one simulator runtime of the image. Usage: run.sh oldest|newest swiftui|uikit|mutants <out dir>
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(mkdir -p "$3" && cd "$3" && pwd)
export TEST_RUNNER_PROBE_DIR="$out/logs"
mkdir -p "$out/logs"

xcodebuild -version | tee "$out/versions.txt"
xcrun simctl list runtimes | tee -a "$out/versions.txt"
udid=$(xcrun simctl list -j devices available | python3 "$here/device.py" "$1" 2>>"$out/versions.txt") || { cat "$out/versions.txt"; exit 1; }
tail -1 "$out/versions.txt"

build=(-project "$here/NavProbe.xcodeproj" -scheme NavProbe -destination "id=$udid" -derivedDataPath "$out/../derived")
xcrun simctl boot "$udid"
xcodebuild build-for-testing "${build[@]}" >"$out/build.log" 2>&1 || { grep -E "error:|BUILD|TEST" "$out/build.log" | sort -u | head -60; exit 1; }
timeout_cmd() { perl -e 'alarm shift; exec @ARGV' "$@"; }
timeout_cmd 420 xcrun simctl bootstatus "$udid" -b >"$out/boot.log" 2>&1
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true

# One pass: its name, its mutants, its time limit in seconds, then arguments of xcodebuild.
pass() {
  local name=$1 mutants=$2 limit=$3; shift 3
  echo "== pass $name at $SECONDS s"
  # A simulator that has just booted can be too slow for the test runner: then no test starts, and the pass runs again.
  for try in 1 2 3; do
    TEST_RUNNER_PROBE_PASS=$name TEST_RUNNER_PROBE_MUTANT=$mutants timeout_cmd "$limit" \
      xcodebuild test-without-building "${build[@]}" -resultBundlePath "$out/$name-$try.xcresult" "$@" >"$out/$name.log" 2>&1
    grep -q "^Test Case .*started" "$out/$name.log" && break
    echo "no test started, try $try"
  done
  grep -E "^Test Case .*(passed|failed)|Executed|error: (-\[)?.*(crash|lost|timed out)" "$out/$name.log" | cut -c1-200
}
t=NavProbeUITests
if [ "$2" != mutants ]; then
  class=SwiftUIProbe; [ "$2" = uikit ] && class=UIKitProbe
  pass main "" 1200 -only-testing:$t/$class -skip-testing:$t/$class/testReduceMotion
else
mutant_args() { for arm in SwiftUIProbe UIKitProbe; do for c in "$@"; do echo "-only-testing:$t/$arm/$c"; done; done; }
# shellcheck disable=SC2046
pass mutants1 accept,long,animate 420 $(mutant_args testP1Edge testP3Held testP7NoAnimation testMenu)
# shellcheck disable=SC2046
pass mutants2 fresh,twice 300 $(mutant_args testP4Buttons testP5State)

xcrun simctl spawn "$udid" defaults write com.apple.Accessibility ReduceMotionEnabled -bool true
xcrun simctl spawn "$udid" notifyutil -p com.apple.accessibility.reduce.motion.status
# shellcheck disable=SC2046
pass reduce "" 200 $(mutant_args testReduceMotion)
fi
echo "== end at $SECONDS s"
cat "$out/logs/verdicts.tsv"
echo "== check"
python3 "$here/check.py" "$2" "$out/logs/verdicts.tsv"
