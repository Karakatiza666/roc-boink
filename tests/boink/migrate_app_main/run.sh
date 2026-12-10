#!/usr/bin/env bash
# scripts/migrate-app-main.py (FL1): what it changes and what it leaves by rule.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
#
# | Case          | File                                   | Expect                          |
# |---------------|----------------------------------------|---------------------------------|
# | web           | app [Model, init!, ops, view], web     | app [Model, main], App.{ init!, view, ops } above init!'s comments |
# | blitz         | app [Model, init!, view], Blitz        | changed                         |
# | build         | a Build.roc on the web platform        | left: a Build.roc is not an App |
# | dvui          | app [Model, init!, view], DVUI         | changed                         |
# | macos         | app [Model, init!, ops, view], macOS   | changed, App.{ init!, view, ops } |
# | fiber         | app on tests/dvui/fiberpf/pf/main.roc  | left: not an App platform       |
# | url           | a URL platform                         | left; changed with --any-platform |
# | main          | app [Model, main]                      | left: already has main          |
# | unknown       | app [Model, init!, view, other]        | exit 1, not changed             |
set -u
work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
mig=$root/scripts/migrate-app-main.py
rm -rf "$work"
mkdir -p "$work"
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
app() { # file platform header
	printf 'app [%s] {\n\tpf: platform "%s",\n\tcore: "../../packages/core/main.roc",\n}\n\nimport core.Ctx\n\nModel : {}\n\n# The first model.\ninit! : Str, Ctx(Model) => Model\ninit! = |_, _| {}\n' "$3" "$2" > "$1"
}
app "$work/web.roc" ../../platforms/web/main.roc 'Model, init!, ops, view'
app "$work/blitz.roc" ../../platforms/blitz/main.roc 'Model, init!, view'
mkdir -p "$work/b"
app "$work/b/Build.roc" ../../platforms/web/main.roc 'Model, init!, view'
app "$work/dvui.roc" ../../platforms/dvui/main.roc 'Model, init!, view'
app "$work/macos.roc" ../../platforms/macos/main.roc 'Model, init!, ops, view'
app "$work/fiber.roc" ../../tests/dvui/fiberpf/pf/main.roc 'Model, init!, view'
app "$work/url.roc" https://example.org/web.tar.zst 'Model, init!, view, keep'
app "$work/main.roc" ../../platforms/web/main.roc 'Model, main'
app "$work/unknown.roc" ../../platforms/web/main.roc 'Model, init!, view, other'
for f in b/Build.roc fiber.roc url.roc main.roc unknown.roc; do cp "$work/$f" "$work/$f.orig"; done

timeout 60 python3 -I "$mig" "$work/web.roc" "$work/blitz.roc" "$work/b/Build.roc" "$work/dvui.roc" "$work/macos.roc" "$work/fiber.roc" "$work/url.roc" "$work/main.roc" > "$work/out" 2> "$work/err"
code=$?
[ $code = 0 ] && ok "exit 0 with files left by rule" || bad "exit $code with files left by rule: $(cat "$work/err")"
want="app [Model, main] {
	pf: platform \"../../platforms/web/main.roc\",
	core: \"../../packages/core/main.roc\",
}

import core.App
import core.Ctx

Model : {}

main = App.{ init!, view, ops }

# The first model.
init! : Str, Ctx(Model) => Model
init! = |_, _| {}
"
[ "$(cat "$work/web.roc")" = "${want%$'\n'}" ] && ok "web: migrated, fields in App order" || bad "web: $(cat "$work/web.roc")"
grep -qx 'main = App.{ init!, view }' "$work/blitz.roc" && head -1 "$work/blitz.roc" | grep -qx 'app \[Model, main\] {' && ok "blitz: migrated" || bad "blitz: $(cat "$work/blitz.roc")"
grep -qx 'main = App.{ init!, view }' "$work/dvui.roc" && head -1 "$work/dvui.roc" | grep -qx 'app \[Model, main\] {' && ok "dvui: migrated" || bad "dvui: $(cat "$work/dvui.roc")"
grep -qx 'main = App.{ init!, view, ops }' "$work/macos.roc" && head -1 "$work/macos.roc" | grep -qx 'app \[Model, main\] {' && ok "macos: migrated" || bad "macos: $(cat "$work/macos.roc")"
for f in b/Build.roc fiber.roc url.roc main.roc; do cmp -s "$work/$f" "$work/$f.orig" && ok "$f: unchanged" || bad "$f: changed"; done
grep -qx "$work/b/Build.roc: left: a Build.roc is not an App" "$work/err" && ok "Build.roc: the rule named" || bad "Build.roc: $(cat "$work/err")"
grep -qx "$work/fiber.roc: left: the platform is not an App platform of the repo" "$work/err" && ok "fiber: the rule named" || bad "fiber: $(cat "$work/err")"
grep -qx "$work/main.roc: left: already has main" "$work/err" && ok "main: the rule named" || bad "main: $(cat "$work/err")"
[ "$(cat "$work/out")" = "$work/web.roc
$work/blitz.roc
$work/dvui.roc
$work/macos.roc" ] && ok "stdout: the changed files" || bad "stdout: $(cat "$work/out")"

timeout 60 python3 -I "$mig" --any-platform "$work/url.roc" "$work/b/Build.roc" > "$work/out2" 2> "$work/err2"
grep -qx 'main = App.{ init!, view, keep }' "$work/url.roc" && cmp -s "$work/b/Build.roc" "$work/b/Build.roc.orig" && ok "--any-platform: the URL app migrated, Build.roc still left" || bad "--any-platform: $(cat "$work/url.roc" "$work/err2")"

timeout 60 python3 -I "$mig" "$work/unknown.roc" > /dev/null 2> "$work/err3"
code=$?
[ $code = 1 ] && cmp -s "$work/unknown.roc" "$work/unknown.roc.orig" && ok "unknown name: exit 1, unchanged" || bad "unknown name: exit $code $(cat "$work/err3")"
exit $fail
