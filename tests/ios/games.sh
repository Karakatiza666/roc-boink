#!/usr/bin/env bash
# The games of rocconstein as iOS apps with their own page for phones (job `games` of ios.yml, which a branch ios-ci-* runs).
#   tests/ios/games.sh build ENGINE GAME...   .tmp/ios/games/GAME.a and its assets, also on Linux
#   tests/ios/games.sh link GAME...           .tmp/ios/sim/GAME.app and .tmp/ios/device/GAME.app
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD out=$PWD/.tmp/ios/games
build() { # ENGINE GAME...
	local eng g dir
	eng=$(cd "$1" && pwd)
	shift
	ROC_BOINK_DIR=$root "$eng/scripts/fetch-roc-boink.sh"
	for g in "$@"; do
		dir=$eng/examples/$g-ios
		rm -rf "${dir:?}" "${out:?}/$g"
		mkdir -p "$out/$g"
		cp -R "$eng/examples/$g" "$dir"
		# The app for Android, on the platform of iOS.
		sed 's#platforms/android/main.roc#platforms/ios/main.roc#' "$dir/android.roc" > "$dir/app.roc"
		grep -q 'platforms/ios/main.roc' "$dir/app.roc"
		rm "$dir/android.roc"
		# Without the cache and with a time limit: the compiler has hung in a second build of a game.
		(cd "$dir" && perl -e 'alarm 480; exec @ARGV' "$root/zig-out/bin/boink" build --roc="$root/tools/roc/roc" --no-cache -j1 --target=arm64mac --opt=speed --output="$out/$g/$g.a" app.roc)
		cp -R "$dir/.boink/app/assets" "$out/$g/assets"
		LC_ALL=C grep -rlaF "$(printf '\216BkOpus\001')" "$out/$g/assets" || { echo "FAIL: $g has no Opus sound in its assets"; exit 1; }
		echo "ios games: $g: $(wc -c < "$out/$g/$g.a") bytes, $(du -sk "$out/$g/assets" | cut -f1) KB of assets"
	done
}
link() { # GAME...
	local g s
	for g in "$@"; do
		for s in sim device; do
			scripts/ios.sh link $s "$out/$g/$g.a" ".tmp/ios/$s/$g.app" --bundle-id "dev.boink.$g" --assets "$out/$g/assets" --orientation landscape --fullscreen
		done
	done
}
"$@"
