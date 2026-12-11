# Helpers of the tests/boink/url_platform_* cases (sourced by their run.sh): an app whose
# header names its platform by a release URL, `.../roc-boink-<name>-<hash>.tar.zst`. boink
# reads the name from the URL's last segment (the hash is everything after its last `-`)
# and picks that platform's target, as it does for a `platforms/<name>/main.roc` path.
# Nothing is fetched: boink emit and emit read only the platform line, and boink check
# stops before roc runs (--roc names a missing file) for the macOS template check.
base=https://github.com/Karakatiza666/roc-boink/releases/download/0.0.2
hash=3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax
# bundle_url NAME: the release URL of bundle roc-boink-NAME.
bundle_url() { printf '%s/roc-boink-%s-%s.tar.zst' "$base" "$1" "$hash"; }
# url_app DIR URL: DIR/app.roc, an app whose only header entry is the platform URL.
url_app() { mkdir -p "$1"; printf 'app [Model, main] {\n\tpf: platform "%s",\n}\n' "$2" > "$1/app.roc"; }
tests=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fail=0
# same_gen WORK URL BOINK WANT_DIR [FLAGS]: `boink emit --out=.` of BOINK beside a URL app gives
# exactly WANT_DIR's .roc and .roc.map.
same_gen() {
	local w=$1 url=$2 f=$3 want=$4; shift 4
	url_app "$w" "$url"
	cp "$f" "$w/"
	local b; b=$(basename "$f" .boink)
	if ! (cd "$w" && timeout 20 "$boink" emit --out=. "$@" "$b.boink" >/dev/null 2>"$w/err.txt"); then
		echo "FAIL $url: boink emit $* $b.boink failed"; head -20 "$w/err.txt"; fail=1; return
	fi
	local bad=0 x
	for x in "$b.roc" "$b.roc.map"; do
		cmp -s "$want/$x" "$w/$x" || { echo "FAIL $url: $x differs from $want/$x"; diff -u "$want/$x" "$w/$x" | head -20; bad=1; fail=1; }
	done
	[ $bad = 0 ] || return
	echo "ok   $url ${*:-}: $b.roc as $(basename "$want")"
}
# emits WORK URL BOINK WANT_TXT|- [FLAGS]: `boink emit` of BOINK beside a URL app gives
# exactly WANT_TXT with exit 1, or (-) compiles with exit 0.
emits() {
	local w=$1 url=$2 f=$3 want=$4; shift 4
	url_app "$w" "$url"
	cp "$f" "$w/"
	local got status
	got=$(cd "$w" && timeout 20 "$boink" emit "$@" "$(basename "$f")" 2>&1 >/dev/null); status=$?
	if [ "$want" = - ]; then
		[ $status -eq 0 ] || { echo "FAIL $url $*: boink emit exit $status, want 0"; printf '%s\n' "$got" | head -12; fail=1; return; }
	else
		[ $status -eq 1 ] || { echo "FAIL $url $*: boink emit exit $status, want 1"; fail=1; }
		[ "$got" = "$(cat "$want")" ] || { echo "FAIL $url $*: the messages differ from $want"; diff <(printf '%s\n' "$got") "$want" | head -12; fail=1; return; }
	fi
	echo "ok   $url ${*:-}: emit $(basename "$f") ${want##*/}"
}
