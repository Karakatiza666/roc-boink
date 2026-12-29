#!/bin/sh
# twin.sh SOURCE DEST: the test app SOURCE of the macOS or the Android platform as an app of the iOS platform. DEST is as deep in the
# repository as SOURCE. The GPU of a Mac ends the long kernel of the GPU app before the test can cancel it, so it gets more steps. The elements `vstack` and `hstack` of macOS are `column` and `row` on a phone.
set -eu
rm -rf "$2"
cp -R "$1" "$2"
rm -rf "$2/.boink"
for f in "$2"/*.roc "$2"/*.boink; do
	sed -e 's|macos: "../../../packages/macos/main.roc"|mobile: "../../../packages/mobile/main.roc"|' \
		-e 's|platforms/macos/main.roc|platforms/ios/main.roc|; s|platforms/android/main.roc|platforms/ios/main.roc|' \
		-e 's|u32s(\[20000\])|u32s([200000])|' -e 's|<vstack|<column|g; s|</vstack|</column|g; s|<hstack|<row|g; s|</hstack|</row|g' "$f" > "$f.new"
	mv "$f.new" "$f"
done
