#!/usr/bin/env bash
# Build the mixer and the decoder of the web audio (platforms/web/audio/) into platforms/web/www/, as
# audio.mixer.wasm and audio.decode.wasm, or run the tests of hostlib/media. The C decoders are
# downloaded once, at a fixed commit and with a checked SHA-256 (hostlib/media/LICENSES.md).
# Usage: scripts/audio-wasm.sh [build | test], from the repo root. Downloads: .tmp/audio-libs/.
set -eu
cd "$(dirname "$0")/.."
zig=tools/zig/zig
libs=.tmp/audio-libs
# get FILE SHA256 URL
get() {
	if ! echo "$2  $libs/$1" | sha256sum -c --status 2> /dev/null; then
		mkdir -p "$libs"
		curl -sSfL -o "$libs/$1" "$3"
		echo "$2  $libs/$1" | sha256sum -c --quiet
	fi
}
get stb_vorbis.c e2de39615080a5b3bbfe7e0457c28b3f8d577a8251d4e8cfb91474284c5446c2 https://raw.githubusercontent.com/nothings/stb/142a31d651b375e93e1c43db82b1c9b49d59c126/stb_vorbis.c
get dr_mp3.h bd539c0cafee96a73b6075607aa3caae375ca1eda7eeb8479b87b33b16212570 https://raw.githubusercontent.com/mackron/dr_libs/dfbebc36e7a17a0f9511798c1bd77d96f0e74413/dr_mp3.h
get dr_wav.h b5e762adf507b1d7ed02bc479475b5520a80522f32fa8e25701c4279e50f5969 https://raw.githubusercontent.com/mackron/dr_libs/dfbebc36e7a17a0f9511798c1bd77d96f0e74413/dr_wav.h

case ${1:-build} in
test)
	$zig test hostlib/media/mixer.zig
	$zig test hostlib/media/decode.zig hostlib/media/decode.c -I"$libs" -lc
	;;
build)
	target=(-target wasm32-wasi -mcpu=generic+simd128 -O ReleaseFast)
	# The memory of the mixer ends at 288 MB: the clips (audio.js lets them have 240 MB), the rings
	# and the reverbs.
	link=(-fno-entry -rdynamic -mexec-model=reactor -fstrip -lc)
	$zig build-exe "${target[@]}" "${link[@]}" --name mixer --stack 131072 --max-memory=301989888 \
		-femit-bin=platforms/web/www/audio.mixer.wasm \
		--dep mixer -Mroot=platforms/web/audio/mixer.zig "${target[@]}" -Mmixer=hostlib/media/mixer.zig
	$zig build-exe "${target[@]}" "${link[@]}" --name decode --stack 1048576 \
		-femit-bin=platforms/web/www/audio.decode.wasm \
		--dep decode -Mroot=platforms/web/audio/decode.zig "${target[@]}" -I"$libs" -cflags -Os -- hostlib/media/decode.c -Mdecode=hostlib/media/decode.zig
	ls -l platforms/web/www/audio.*.wasm
	;;
*)
	echo "usage: scripts/audio-wasm.sh [build | test]" >&2
	exit 2
	;;
esac
