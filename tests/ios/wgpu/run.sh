#!/usr/bin/env bash
# The check of the static wgpu-native for iOS, on a Mac (the section ios-wgpu of .github/workflows/macos.yml). First run
# `zig build -Dgpu ios-wgpu`.
#   run.sh link TARGET SDK LIB_DIR OUT.app   triangle.m linked with LIB_DIR/libwgpu_native.a
#   run.sh sim OUT.app                       the app in the booted simulator: its pixel checks must pass
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
include=${WGPU_INCLUDE:-zig-out/ios/include}
bundle=dev.boink.wgpu-triangle

link() { # TARGET SDK LIB_DIR OUT.app
	local target=$1 sdk=$2 lib_dir=$3 app=$4
	rm -rf "$app"
	mkdir -p "$app"
	xcrun --sdk "$sdk" clang -target "$target" -fobjc-arc -O2 -Wall -Werror -I"$include" "$here/triangle.m" "$lib_dir/libwgpu_native.a" \
		-framework UIKit -framework Foundation -framework QuartzCore -framework Metal -framework CoreGraphics \
		-Wl,-dead_strip -o "$app/triangle"
	cat >"$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle</string>
<key>CFBundleExecutable</key><string>triangle</string>
<key>CFBundleName</key><string>triangle</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>UILaunchScreen</key><dict/>
</dict></plist>
PLIST
	codesign --force --sign - "$app"
	echo "wgpu-ios: linked $target: $(wc -c <"$app/triangle" | tr -d ' ') bytes"
	xcrun strip -o "$app.stripped" "$app/triangle" 2>/dev/null
	echo "wgpu-ios: stripped: $(wc -c <"$app.stripped" | tr -d ' ') bytes"
	otool -l "$app/triangle" | grep -A4 LC_BUILD_VERSION
	otool -L "$app/triangle"
}

sim() { # OUT.app
	local log=$1.log
	xcrun simctl install booted "$1"
	perl -e 'alarm 180; exec @ARGV' xcrun simctl launch --console-pty --terminate-running-process booted "$bundle" >"$log" 2>&1 || true
	tr -d '\r' <"$log"
	tr -d '\r' <"$log" | grep -qx 'wgpu-ios: PASS'
}

case "${1:-}" in
link) link "$2" "$3" "$4" "$5" ;;
sim) sim "$2" ;;
*) sed -n '2,5p' "$0" >&2; exit 2 ;;
esac
