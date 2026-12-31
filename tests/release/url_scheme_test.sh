#!/usr/bin/env bash
# `boink build --url-scheme=NAME` (RT13, zig/boink/src/urlscheme.zig): the registration files it writes
# next to the executable, against the goldens of tests/release/url_scheme/. A fake roc (a script that
# writes the file `--output=` names) stands in for the build, so no app is compiled.
#
# | Case | Build | Expect |
# |---|---|---|
# | Linux | a Blitz app | app.desktop (golden, @EXE@ is the executable's absolute path) |
# | Windows | a Blitz app, --target=x64mingw | app-url-scheme.ps1 (golden); no .desktop |
# | macOS | a macOS app | app-url-types.plist (golden) |
# | no --output | a Blitz app | the executable is APP_DIR/NAME, the .desktop beside it |
# | web | a web app | exit 2, a message, no file |
# | name | `Notes`, `https`, ` ` | exit 2 each |
# | check | `boink check --url-scheme=x` | exit 2 |
# | failed build | the fake roc exits 1 | exit 1 and no file |
#
# Run from anywhere: bash tests/release/url_scheme_test.sh. It needs zig-out/bin/boink (zig build boink).
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 1
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"
boink=$root/zig-out/bin/boink
[ -x "$boink" ] || { echo "url_scheme_test: no $boink (tools/zig/zig build boink)" >&2; exit 1; }
gold=$root/tests/release/url_scheme
w=$(mktemp -d "$TMPDIR/url-scheme.XXXXXX")
trap 'rm -rf "${w:?}"' EXIT
fails=0
fail() { echo "url_scheme_test: FAIL $*"; fails=$((fails + 1)); }
# The fake roc: `roc build ... --output=PATH ... app.roc` writes PATH (an executable); FAKE_ROC_EXIT is its exit.
cat > "$w/roc" << 'EOF'
#!/bin/sh
out=
for a in "$@"; do case $a in --output=*) out=${a#--output=} ;; esac; done
[ -z "$out" ] || { printf '#!/bin/sh\n' > "$out"; chmod +x "$out"; }
echo "0 errors and 0 warnings found in 1 ms"
exit "${FAKE_ROC_EXIT:-0}"
EOF
chmod +x "$w/roc"
# app NAME PLATFORM: the directory $w/NAME with app.roc on the platform (a path as the examples have).
app() {
	mkdir -p "$w/$1"
	printf 'app [main] { pf: platform "../../platforms/%s/main.roc" }\n\nmain = {}\n' "$2" > "$w/$1/app.roc"
}
same() { # FILE GOLDEN [SUBST]: FILE equals the golden, with @EXE@ replaced by SUBST
	local want
	want=$(sed "s|@EXE@|${3:-}|g" "$gold/$2")
	[ "$(cat "$1" 2> /dev/null)" = "$want" ] || { fail "$1 is not $2:"; diff <(echo "$want") "$1" | head -10; }
}

app linux blitz
mkdir -p "$w/linux/out"
(cd "$w/linux" && "$boink" build --roc="$w/roc" --url-scheme=notes --output="$w/linux/out/app" app.roc > "$w/linux.out" 2>&1) || fail "linux: exit $?: $(cat "$w/linux.out")"
same "$w/linux/out/app.desktop" app.desktop "$w/linux/out/app"
[ ! -e "$w/linux/out/app-url-scheme.ps1" ] || fail "linux: a Windows script"

app windows blitz
mkdir -p "$w/windows/out"
(cd "$w/windows" && "$boink" build --roc="$w/roc" --target=x64mingw --url-scheme=notes --output="$w/windows/out/app.exe" app.roc > "$w/windows.out" 2>&1) || fail "windows: exit $?: $(cat "$w/windows.out")"
same "$w/windows/out/app-url-scheme.ps1" app-url-scheme.ps1
[ ! -e "$w/windows/out/app.desktop" ] || fail "windows: a .desktop"

app mac macos
(cd "$w/mac" && "$boink" build --roc="$w/roc" --url-scheme=notes --output="$w/mac/app" app.roc > "$w/mac.out" 2>&1) || fail "macos: exit $?: $(cat "$w/mac.out")"
same "$w/mac/app-url-types.plist" app-url-types.plist

# No --output: boink names the executable APP_DIR/NAME and the file is beside it.
app plain blitz
(cd "$w" && "$boink" build --roc="$w/roc" --url-scheme=notes plain/app.roc > "$w/plain.out" 2>&1) || fail "plain: exit $?: $(cat "$w/plain.out")"
same "$w/plain/app.desktop" app.desktop "$w/plain/app"
[ -x "$w/plain/app" ] || fail "plain: no executable $w/plain/app"

# Refused.
app web web
(cd "$w/web" && "$boink" build --roc="$w/roc" --url-scheme=notes --output="$w/web/app" app.roc > "$w/web.out" 2>&1) && fail "web: exit 0"
grep -q 'web app has URLs of its own' "$w/web.out" || fail "web: no message: $(cat "$w/web.out")"
for n in Notes https 'a b' ''; do
	(cd "$w/linux" && "$boink" build --roc="$w/roc" --url-scheme="$n" --output="$w/linux/x" app.roc > "$w/name.out" 2>&1) && fail "name '$n': exit 0"
	grep -q 'boink: --url-scheme=' "$w/name.out" || fail "name '$n': no message: $(cat "$w/name.out")"
done
(cd "$w/linux" && "$boink" check --roc="$w/roc" --url-scheme=notes app.roc > "$w/check.out" 2>&1) && fail "check: exit 0"
grep -q 'option of boink build' "$w/check.out" || fail "check: no message: $(cat "$w/check.out")"
app broken blitz
(cd "$w/broken" && FAKE_ROC_EXIT=1 "$boink" build --roc="$w/roc" --url-scheme=notes --output="$w/broken/app" app.roc > "$w/broken.out" 2>&1) && fail "broken: exit 0"
[ ! -e "$w/broken/app.desktop" ] || fail "broken: a .desktop after a failed build"

[ $fails -eq 0 ] || exit 1
echo "[url-scheme-test] ok: --url-scheme writes the .desktop, the PowerShell script and the plist entry (goldens), names the executable with no --output, and refuses web apps, bad names, check and a failed build"
