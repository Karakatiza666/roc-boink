#!/usr/bin/env bash
# `boink bundle` of a package with templates (WT-P4): boink check, then the archive with every
# .boink, .js, .ts, .css, .roc and package.toml of the package, and the compiled .roc of each
# template, which `roc bundle` needs. An app gets the archive by its URL and checks. A plain
# module of the package uses a type of a template, which a stub module would not have.
# Also: a template error gives no archive; `boink bundle` of an app is still the macOS one.
# No network: core and html are in the cache under URLs that do not resolve.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
repo=$(cd "$(dirname "$0")/../../.." && pwd)
fail=0
server=
trap '[ -n "$server" ] && kill "$server" 2>/dev/null' EXIT

rm -rf "$work"; mkdir -p "$work"
work=$(cd "$work" && pwd)
# A cache of its own: the real one's packages, plus core and html under the URLs below.
real=${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages
export XDG_CACHE_HOME=$work/cache
cache=$XDG_CACHE_HOME/roc/packages
mkdir -p "$cache"
core_hash=2ofTgesjS6payq9QQBJF3azSxoDW4EEjmvLVYDC8xJN8
html_hash=32L5k5DXadhmQePQrTHxBbc2hnjPCMgB8mHp7xEDvcX
for d in "$real"/*; do
	# core and html get their own entries below, with nothing linked from an earlier test.
	case ${d##*/} in "$core_hash"* | "$html_hash"*) continue ;; esac
	[ -e "$d" ] && ln -s "$d" "$cache/"
done

core=https://127.0.0.1.invalid/x/$core_hash.tar.zst
html=https://127.0.0.1.invalid/x/$html_hash.tar.zst
# `roc bundle` type checks the package against the header's URLs: copies of this tree.
cp -r "$repo/packages/core" "$cache/$core_hash"
cp -r "$repo/packages/html" "$cache/$html_hash"
sed -i "s#\"\.\./core/main\.roc\"#\"$core\"#" "$cache/$html_hash/main.roc"

lib=$work/lib
mkdir -p "$lib/notes"
printf 'package [Card, Total] {\n\tcore: "%s",\n\thtml: "%s",\n}\n' "$core" "$html" > "$lib/main.roc"
cat > "$lib/Card.boink" <<'T'
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<button onclick={|_| count = count + 1}>{count}</button>
T
printf 'import Card\n\nTotal := {}.{\n\tstart : Card.Model\n\tstart = { count: 0 }\n}\n' > "$lib/Total.roc"
echo 'export default () => {}' > "$lib/Chart.js"
echo 'export const x: number = 1' > "$lib/util.ts"
echo 'button { color: red }' > "$lib/Card.css"
echo 'description = "cards"' > "$lib/package.toml"
# Not files of the package.
echo 'notes' > "$lib/README.md"
echo 'x' > "$lib/notes/inner.js"
before=$(cd "$lib" && find . -type f ! -path './.boink/*' | LC_ALL=C sort)

got=$(cd "$work" && timeout 600 "$boink" bundle --roc="$roc" --output-dir="$work/out" lib 2>&1)
status=$?
archive=$(cd "$work/out" 2>/dev/null && ls ./*.tar.zst 2>/dev/null | head -1)
archive=${archive#./}
if [ $status -ne 0 ] || [ -z "$archive" ]; then
	echo "FAIL boink bundle: exit $status"; printf '%s\n' "$got" | head -30; exit 1
fi
echo "ok   boink bundle writes an archive"
printf '%s\n' "$got" | grep -qF "out/$archive" && echo "ok   it prints the file name" || { echo "FAIL the file name is not printed"; fail=1; }

listed=$(tar --zstd -tf "$work/out/$archive" | sed 's#^\./##' | LC_ALL=C sort | tr '\n' ' ')
want='Card.boink Card.css Card.roc Chart.js Total.roc main.roc package.toml util.ts '
if [ "$listed" = "$want" ]; then echo "ok   the files of the archive"; else echo "FAIL the archive holds: $listed, want: $want"; fail=1; fi
after=$(cd "$lib" && find . -type f ! -path './.boink/*' | LC_ALL=C sort)
[ "$before" = "$after" ] && echo "ok   the package folder is unchanged" || { echo "FAIL the package folder changed: $after"; fail=1; }
ls "$lib/.boink" | grep -q bundle && { echo "FAIL the work folder stays"; fail=1; }

# An app gets the archive by its URL.
port=8942
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$work/out" >/dev/null 2>&1 &
server=$!
for _ in $(seq 100); do
	(exec 3<>/dev/tcp/127.0.0.1/$port) 2>/dev/null && break
	sleep 0.1
done
mkdir -p "$work/app"
pf=$(realpath --relative-to="$work/app" "$repo/platforms/web/main.roc")
cat > "$work/app/app.roc" <<A
app [Model, main] {
	pf: platform "$pf",
	core: "$core",
	html: "$html",
	charts: "http://127.0.0.1:$port/$archive",
}

import core.App
import core.View
import core.Ctx
import core.Template
import charts.Card
import charts.Total

Model : Card.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Total.start

view : View(Model)
view = Card.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Card.ops
A
got=$(cd "$work/app" && timeout 600 "$boink" check --roc="$roc" --replace-dep "$core" "$repo/packages/core/main.roc" --replace-dep "$html" "$repo/packages/html/main.roc" app.roc 2>&1)
if [ $? -eq 0 ]; then echo "ok   an app checks with the archive"; else echo "FAIL check of the app:"; printf '%s\n' "$got" | head -30; fail=1; fi

# A template error stops the command: no archive.
echo '<div>' >> "$lib/Card.boink"
got=$(cd "$lib" && timeout 600 "$boink" bundle --roc="$roc" --output-dir="$work/none" 2>&1)
status=$?
if [ $status -eq 1 ] && printf '%s\n' "$got" | grep -q 'UNCLOSED TAG' && ! ls "$work/none"/*.tar.zst >/dev/null 2>&1; then
	echo "ok   a template error gives no archive"
else
	echo "FAIL a template error: exit $status"; printf '%s\n' "$got" | head -20; fail=1
fi

# An app file is the macOS command's, a folder with no package an error.
got=$(cd "$work/app" && timeout 60 "$boink" bundle 2>&1)
printf '%s\n' "$got" | grep -qE 'it runs on macOS only|is not an app of the macOS platform' && echo "ok   an app goes to the macOS bundle" || { echo "FAIL bundle of an app:"; printf '%s\n' "$got" | head; fail=1; }
got=$(cd "$work" && timeout 60 "$boink" bundle --roc="$roc" app 2>&1); status=$?
if [ $status -eq 2 ] && printf '%s\n' "$got" | grep -q 'is no package'; then echo "ok   a folder with no package"; else echo "FAIL a folder with no package: exit $status: $got"; fail=1; fi

exit $fail
