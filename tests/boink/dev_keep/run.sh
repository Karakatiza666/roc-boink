#!/usr/bin/env bash
# `boink dev` and the kept model (docs/DEV-MODEL-KEEP.md 7.1, step D4b), one build per run
# (--max-seconds=1); ../dev_sse.py reads the dev server's event stream.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo
# root; the work dir is .tmp/boink-test/dev_keep, so each app copy is four levels deep).
#
# | Case | App                                  | Want                                            |
# |------|--------------------------------------|-------------------------------------------------|
# | 1    | examples/todomvc_l3                     | `keep` in the copy's `App.{ ... }`; it saves JSON |
# | 2    | examples/jsbench_l3/app.roc             | no `keep`; one line names `Random.Seed`, and    |
# |      |                                      | a second run says nothing (the same types)      |
# | 3    | examples/todomvc_l3 with its own `keep` | the copy is the app; its `keep` saves           |
# | 4    | examples/blitz/todos_l3/todos.roc (`keep`)  | `on main`; `dev: {}` in the copy's `App.{ ... }`  |
# | 5    | examples/blitz/todomvc (`ops`) | `on main`; `dev: {}, keep` in the copy's        |
# |      |                                      | `App.{ ... }` and the generated `keep`          |
# | 6    | a Blitz app whose `main` is no       | `off`, the reason; the copy is the app          |
# |      | `App.{ ... }` literal                |                                                 |
# | 7    | routed/ (each form of route) with a  | `off`, the reason; then, with the codec in the  |
# |      | `Theme` of a package in the model    | package, `on main` (a `Form` in a page too);    |
# |      |                                      | `load` keeps the address                        |
# | 8    | routed/, where `Theme` has a record of a | `off`, one line that names roc-lang/roc#14511,   |
# |      | page (roc crashes on the codec)      | and roc is not tried again for the same types   |
# Both platforms take `main : App(Model)` (FL1): there is no keep flavor; the web check
# platform reads `main.?keep`.
# Cases 1 and 2 also read the `reload` message (dev_sse.py logs it): `nokeep` is "" for
# todomvc and names `Random.Seed` for jsbench (dev.zig `sendReload`, the D4d page reads it).
# Cases 4 to 6 (the one Blitz platform, FL1) run `boink check --dev-keep`, which stages the
# app with `dev` and `keep` in its `App.{ ... }` literal and checks it (no host needed).
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
fail=0
ok() { echo "PASS dev_keep: $1"; }
bad() { echo "FAIL dev_keep: $1"; fail=1; }
dev() { # app.roc log: boink dev for one build, with a time limit; the messages to <log>.messages
	python3 -I "$here/../dev_sse.py" "${2%.log}.messages" timeout 300 "$boink" dev --roc="$roc" --port=0 --max-seconds=1 "$1" >"$2" 2>&1
	grep -q 'build 1 ok' "$2" || { bad "$1: no good build"; head -40 "$2"; return 1; }
}
save() { timeout 60 node "$here/save.mjs" "$1"; }
rm -rf "$work"
mkdir -p "$work/todomvc" "$work/jsbench" "$work/own"
# Copies four levels deep: each relative path of a header gets ../../.
sed 's#"\.\./#"../../../#g' examples/todomvc_l3/app.roc >"$work/todomvc/app.roc"
sed 's#"\.\./#"../../../#g' examples/jsbench_l3/app.roc >"$work/jsbench/jsbench.roc"
sed -e 's#"\.\./#"../../../#g' -e 's/^main = App\.{ init!, view }$/main = App.{ init!, view, keep }/' examples/todomvc_l3/app.roc >"$work/own/app.roc"
printf '\nkeep : Ctx.Keep(Model)\nkeep = { save: |_m| Ok("own"), load: |_text, fresh| Ok(fresh) }\n' >>"$work/own/app.roc"

grep -qx 'main = App.{ init!, view, keep }' "$work/own/app.roc" || bad "3 own: no copy with keep (examples/todomvc_l3/app.roc changed)"

# 1. todomvc: the generated `keep` in the copy's `App.{ ... }`, and the check platform calls it.
if dev "$work/todomvc/app.roc" "$work/todomvc.log"; then
	copy=$work/todomvc/.boink/app/app.roc
	if grep -qx 'main = App.{ init!, view, keep }' "$copy" && grep -q '^keep : Ctx.Keep(Model)$' "$copy" && grep -q '^keep = { save: |m| Json.to_str_try(m)' "$copy"; then
		ok "1 todomvc: the copy gives and defines keep"
	else bad "1 todomvc: no keep in the copy"; fi
	grep -qx 'on main' "$work/todomvc/.boink/app.keep" && ok "1 todomvc: keep state on main" || bad "1 todomvc: keep state $(cat "$work/todomvc/.boink/app.keep" 2>&1)"
	s=$(save "$work/todomvc/.boink/app/web/app.wasm")
	case $s in '1 {'*'"todos":'*) ok "1 todomvc: the build saves the model as JSON" ;; *) bad "1 todomvc: keep_save gave: $s" ;; esac
	m=$(cat "$work/todomvc.messages" 2>/dev/null)
	[ "$m" = '{"type":"reload","build":1,"nokeep":""}' ] && ok "1 todomvc: the reload message has an empty nokeep" || bad "1 todomvc: the reload message: $m"
fi

# 2. jsbench: Random.Seed has no codec: built without keep, one line, once.
if dev "$work/jsbench/jsbench.roc" "$work/jsbench.log"; then
	n=$(grep -c 'Random\.Seed' "$work/jsbench.log")
	[ "$n" = 1 ] && grep -q '^boink dev: the model is not kept over a build: no JSON codec for `Random.Seed` (it has no `parser_for`)' "$work/jsbench.log" \
		&& ok "2 jsbench: one line names Random.Seed" || { bad "2 jsbench: $n lines name Random.Seed"; cat "$work/jsbench.log"; }
	copy=$work/jsbench/.boink/jsbench/jsbench.roc
	! grep -qE '^keep|, keep \}|Added by boink dev' "$copy" && ok "2 jsbench: the copy has no keep" || bad "2 jsbench: keep left in the copy"
	grep -q '^off [0-9a-f]* no JSON codec for `Random.Seed` (it has no `parser_for`)$' "$work/jsbench/.boink/jsbench.keep" && ok "2 jsbench: keep state off" || bad "2 jsbench: keep state $(cat "$work/jsbench/.boink/jsbench.keep" 2>&1)"
	s=$(save "$work/jsbench/.boink/jsbench/web/app.wasm")
	[ "$s" = "0 no keep" ] && ok "2 jsbench: no keep" || bad "2 jsbench: keep_save gave: $s"
	m=$(head -1 "$work/jsbench.messages" 2>/dev/null)
	[ "$m" = '{"type":"reload","build":1,"nokeep":"no JSON codec for `Random.Seed` (it has no `parser_for`)"}' ] && ok "2 jsbench: the reload message has nokeep naming Random.Seed" || bad "2 jsbench: the reload message: $m"
	if dev "$work/jsbench/jsbench.roc" "$work/jsbench2.log"; then
		! grep -q 'Random\.Seed' "$work/jsbench2.log" && ok "2 jsbench: no line for the same types" || bad "2 jsbench: the line again for the same types"
	fi
fi

# 3. An app's own keep: left as it is, and the check platform calls it.
if dev "$work/own/app.roc" "$work/own.log"; then
	copy=$work/own/.boink/app/app.roc
	# The copy is the app with deeper header paths (main.zig `deepen`).
	cmp -s <(sed 's#\(\.\./\)*##g' "$copy") <(sed 's#\(\.\./\)*##g' "$work/own/app.roc") && ok "3 own: the copy is the app" || bad "3 own: the copy differs from the app"
	s=$(save "$work/own/.boink/app/web/app.wasm")
	[ "$s" = "1 own" ] && ok "3 own: the app's keep saves" || bad "3 own: keep_save gave: $s"
fi
# 4 to 6. The one Blitz platform: the dev build's `App.{ ... }` literal (FL1).
check() { # app.roc log [roc options]: boink check --dev-keep, with a time limit
	local app=$1 log=$2
	shift 2
	timeout 300 "$boink" check --roc="$roc" --dev-keep "$@" "$app" >"$log" 2>&1
}
mkdir -p "$work/blitz" "$work/blitz_tpl" "$work/blitz_nolit"
sed 's#"\.\./\.\./\.\./#"../../../../#g' examples/blitz/todos_l3/todos.roc >"$work/blitz/todos.roc"
cp examples/blitz/todos_l3/tw.css "$work/blitz/"
sed 's#"\.\./\.\./\.\./#"../../../../#g' examples/blitz/todomvc/app.roc >"$work/blitz_tpl/app.roc"
cp examples/blitz/todomvc/TodoMvc.boink "$work/blitz_tpl/"
check "$work/blitz/todos.roc" "$work/blitz.log"
grep -qx "on main" "$work/blitz/.boink/todos.keep" && ok "4 Blitz todos: keep state on main" || { bad "4 Blitz todos: keep state $(cat "$work/blitz/.boink/todos.keep" 2>&1)"; tail -20 "$work/blitz.log"; }
grep -qx 'main = App.{ init!, view, keep, dev: {} }' "$work/blitz/.boink/todos/todos.roc" && ok "4 Blitz todos: dev in the copy's App literal" || { bad "4 Blitz todos: the copy's main: $(grep '^main = ' "$work/blitz/.boink/todos/todos.roc")"; }
grep -q '^No errors found' "$work/blitz.log" && ok "4 Blitz todos: the dev build checks" || { bad "4 Blitz todos: roc check"; tail -20 "$work/blitz.log"; }
check "$work/blitz_tpl/app.roc" "$work/blitz_tpl.log"
grep -qx "on main" "$work/blitz_tpl/.boink/app.keep" && ok "5 blitz todomvc: keep state on main" || { bad "5 blitz todomvc: keep state $(cat "$work/blitz_tpl/.boink/app.keep" 2>&1)"; tail -20 "$work/blitz_tpl.log"; }
grep -qx 'main = App.{ init!, view, ops, dev: {}, keep }' "$work/blitz_tpl/.boink/app/app.roc" && grep -q '^keep = { save: |m| Json.to_str_try(m)' "$work/blitz_tpl/.boink/app/app.roc" && grep -q '^No errors found' "$work/blitz_tpl.log" \
	&& ok "5 blitz todomvc: the copy gets dev and keep and checks" || { bad "5 blitz todomvc: no dev or keep in the copy, or roc check"; tail -20 "$work/blitz_tpl.log"; }
# 6. `main` is not an `App.{ ... }` literal: no dev build, with the reason.
sed -e 's#"\.\./\.\./\.\./#"../../../../#g' -e 's/^main = App\.{ init!, view, keep }$/main = the_app\n\nthe_app = App.{ init!, view, keep }/' examples/blitz/todos_l3/todos.roc >"$work/blitz_nolit/todos.roc"
cp examples/blitz/todos_l3/tw.css "$work/blitz_nolit/"
check "$work/blitz_nolit/todos.roc" "$work/blitz_nolit.log"
grep -q '^off 0 `main` is not an `App.{ ... }` literal$' "$work/blitz_nolit/.boink/todos.keep" && grep -q 'is not an `App.{ ... }` literal: the build has no dev mode' "$work/blitz_nolit.log" \
	&& ok "6 Blitz main not a literal: off, said" || { bad "6 Blitz main not a literal: $(cat "$work/blitz_nolit/.boink/todos.keep" 2>&1)"; tail -20 "$work/blitz_nolit.log"; }
grep -q 'dev: {}' "$work/blitz_nolit/.boink/todos/todos.roc" && bad "6 Blitz main not a literal: the copy has dev" || ok "6 Blitz main not a literal: the copy has no dev"
# 7. A routed app: `Route` has a codec, and a codec that the user adds in a package is seen.
mkdir -p "$work/routed"
cp -r "$here/routed/." "$work/routed/"
theme=$work/routed/shared/Theme.roc
sed -i '/_for : _$/d' "$theme"
check "$work/routed/app.roc" "$work/routed.log"
grep -q 'no JSON codec for `Theme` (it has no `[a-z_]*_for`)' "$work/routed.log" && ok "7 routed: no codec, the line names Theme" || { bad "7 routed: no line"; tail -20 "$work/routed.log"; }
sed -i 's/^\tis_eq : _$/&\n\tencoder_for : _\n\tparser_for : _/' "$theme"
check "$work/routed/app.roc" "$work/routed.log"
grep -qx "on main" "$work/routed/.boink/app.keep" && ok "7 routed: kept with the codec in the package" || { bad "7 routed: keep state $(cat "$work/routed/.boink/app.keep" 2>&1)"; tail -20 "$work/routed.log"; }
grep -q '^boink_at = |m, fresh|' "$work/routed/.boink/app/app.roc" && ok "7 routed: load keeps the address" || bad "7 routed: no boink_at"
# 8. A type of the app with a record that the page has too: roc crashes on the codec, and boink tells that once.
# When roc keeps this model, roc-lang/roc#14511 is repaired: remove the case, and `BoinkKept` in zig/boink/src/routes.zig.
sed -i 's/System/System({ id : U64 })/' "$theme"
check "$work/routed/app.roc" "$work/crash.log"
grep -q '^boink dev: the model is not kept over a build: roc crashes on the JSON codec of the model (roc-lang/roc#14511)\.' "$work/crash.log" && ok "8 crash: one line names the issue" || { bad "8 crash: no line"; tail -20 "$work/crash.log"; }
grep -q '^off [0-9a-f]* roc crashes on the JSON codec' "$work/routed/.boink/app.keep" && ok "8 crash: keep state off, with the reason" || bad "8 crash: keep state $(cat "$work/routed/.boink/app.keep" 2>&1)"
check "$work/routed/app.roc" "$work/crash2.log"
grep -q 'crash' "$work/crash2.log" && { bad "8 crash: roc runs on the codec again"; tail -20 "$work/crash2.log"; } || ok "8 crash: not tried again for the same types"
exit $fail
