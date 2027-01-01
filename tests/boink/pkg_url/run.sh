#!/usr/bin/env bash
# A URL package that holds .boink files (WT-P1): boink finds it in roc's package cache (or has
# `roc deps` download it), copies it into the app's `.boink/` and compiles its templates, as
# for a local package. No network: the package URL does not resolve, so the first cases pass
# only with the package from the cache; the download case serves it from 127.0.0.1.
# core and html are named by URLs that --replace-dep maps to this tree.
# Also CORE MISMATCH (the package names another core) and PACKAGE BOINK (package.toml asks for
# a later boink).
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
repo=$(cd "$(dirname "$0")/../../.." && pwd)
fail=0
server=
trap '[ -n "$server" ] && kill "$server" 2>/dev/null' EXIT

rm -rf "$work"; mkdir -p "$work"
work=$(cd "$work" && pwd)
# A cache of its own: the real one's packages (msgpack and so on, which the platform needs),
# plus the packages of this case.
real=${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages
export XDG_CACHE_HOME=$work/cache
cache=$XDG_CACHE_HOME/roc/packages
mkdir -p "$cache"
for d in "$real"/*; do [ -e "$d" ] && ln -s "$d" "$cache/"; done

hash=CpTSSk1RTv6AVcs2Lxhxu88dvC7RSJSmyeHbcxd9YonB
url=https://127.0.0.1.invalid/x/$hash.tar.zst
core=https://127.0.0.1.invalid/x/2ofTgesjS6payq9QQBJF3azSxoDW4EEjmvLVYDC8xJN8.tar.zst
html=https://127.0.0.1.invalid/x/32L5k5DXadhmQePQrTHxBbc2hnjPCMgB8mHp7xEDvcX.tar.zst
# `roc bundle` and `roc deps` of a package want its dependencies: empty packages stand in.
for u in "$core" "$html"; do
	h=${u##*/}; h=${h%.tar.zst}
	rm -f "$cache/$h"; mkdir -p "$cache/$h"; echo 'package [] {}' > "$cache/$h/main.roc"
done
deps=(--replace-dep "$core" "$repo/packages/core/main.roc" --replace-dep "$html" "$repo/packages/html/main.roc")

# package DIR CORE_URL: the package `charts`, one template.
package() {
	mkdir -p "$1"
	printf 'package [Card] {\n\tcore: "%s",\n\thtml: "%s",\n}\n' "$2" "$html" > "$1/main.roc"
	cat > "$1/Card.boink" <<'T'
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<button onclick={|_| count = count + 1}>{count}</button>
T
}
# app DIR PACKAGE_URL: a web app whose view is the package's template.
app() {
	mkdir -p "$1"
	local pf
	pf=$(realpath --relative-to="$1" "$repo/platforms/web/main.roc")
	cat > "$1/app.roc" <<A
app [Model, main] {
	pf: platform "$pf",
	core: "$core",
	html: "$html",
	charts: "$2",
}

import core.App
import core.View
import core.Ctx
import core.Template
import charts.Card

Model : Card.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Card.init!(args, ctx)

view : View(Model)
view = Card.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Card.ops
A
}
# check APP_DIR: boink check in it; sets $got and $status.
check() {
	got=$(cd "$1" && timeout 300 "$boink" check --roc="$roc" "${deps[@]}" app.roc 2>&1)
	status=$?
}
# expect NAME STATUS TEXT: the last check exited with STATUS and said TEXT.
expect() {
	if [ $status -eq "$2" ] && printf '%s\n' "$got" | grep -qF "$3"; then
		echo "ok   $1"
	else
		echo "FAIL $1: exit $status (want $2), want '$3' in:"; printf '%s\n' "$got" | head -30; fail=1
	fi
}

package "$cache/$hash" "$core"
app "$work/a" "$url"
check "$work/a"
expect "check of an app with a URL package from the cache" 0 "No errors found"
[ -f "$work/a/.boink/app/_pkg/charts/Card.roc" ] || { echo "FAIL the package template is not compiled into the copy"; fail=1; }
printf '%s\n' "$got" | grep -q 'PACKAGE BOINK\|CORE MISMATCH' && { echo "FAIL a warning or error with no cause"; fail=1; }

# A package.toml that asks for a later boink: a warning only.
printf 'description = "charts"\nboink = "999.0.0"\n' > "$cache/$hash/package.toml"
check "$work/a"
expect "PACKAGE BOINK warning, check passes" 0 'the package `charts` is for boink 999.0.0 or later'
expect "PACKAGE BOINK title" 0 "○ PACKAGE BOINK"
printf 'boink = "0.0.1"\n' > "$cache/$hash/package.toml"
check "$work/a"
if printf '%s\n' "$got" | grep -q 'PACKAGE BOINK'; then echo "FAIL PACKAGE BOINK for an older boink"; fail=1; else echo "ok   no PACKAGE BOINK for an older boink"; fi

# A template error of the package is reported: boink did compile it.
rm "$cache/$hash/package.toml"
cp "$cache/$hash/Card.boink" "$work/Card.boink"
echo '<div>' >> "$cache/$hash/Card.boink"
check "$work/a"
expect "a broken template of the URL package" 1 'UNCLOSED TAG'
cp "$work/Card.boink" "$cache/$hash/Card.boink"

# Another core than the app's: an error before roc runs (the roc here does not exist).
package "$cache/$hash" "https://127.0.0.1.invalid/x/2rQSJyTXLwNTebeBe7CFspjEYinEx6m1Ta8R3jVvThPT.tar.zst"
got=$(cd "$work/a" && timeout 60 "$boink" check --roc="$work/no-roc" app.roc 2>&1); status=$?
expect "CORE MISMATCH" 1 "CORE MISMATCH"
expect "CORE MISMATCH names both" 1 "the package \`charts\` names core \`https://127.0.0.1.invalid/x/2rQSJyTXLwNTebeBe7CFspjEYinEx6m1Ta8R3jVvThPT.tar.zst\`, the app names \`$core\`"

# The same package by a path works as before, with no CORE MISMATCH when the core is the same.
package "$work/lib" "$core"
app "$work/l" "../lib/main.roc"
check "$work/l"
expect "check of an app with a local package" 0 "No errors found"

# A package that is not in the cache is downloaded (`roc deps`), from a server on 127.0.0.1.
# `roc bundle` wants each exposed module as a file: an empty Card.roc, which boink replaces
# with the compiled template.
package "$work/src" "$core"
echo 'Card :: [].{}' > "$work/src/Card.roc"
bundled=$(cd "$work/src" && "$roc" bundle main.roc Card.roc Card.boink 2>&1)
tar=$(cd "$work/src" && ls ./*.tar.zst 2>/dev/null | head -1)
if [ -z "$tar" ]; then
	echo "FAIL roc bundle made no archive:"; printf '%s\n' "$bundled" | head -20; exit 1
fi
tar=${tar#./}
port=8941
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$work/src" >/dev/null 2>&1 &
server=$!
for _ in $(seq 100); do
	(exec 3<>/dev/tcp/127.0.0.1/$port) 2>/dev/null && break
	sleep 0.1
done
app "$work/d" "http://127.0.0.1:$port/$tar"
check "$work/d"
expect "check downloads a URL package that is not in the cache" 0 "No errors found"
[ -f "$cache/${tar%.tar.zst}/Card.boink" ] || { echo "FAIL the package is not in the cache"; fail=1; }

exit $fail
