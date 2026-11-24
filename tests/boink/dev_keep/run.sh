#!/usr/bin/env bash
# `boink dev` and the kept model (docs/DEV-MODEL-KEEP.md 7.1, step D4b), with a stand-in
# for the dev server (server.mjs) and one build per run (--max-seconds=1).
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo
# root; the work dir is .tmp/boink-test/dev_keep, so each app copy is four levels deep).
#
# | Case | App                                  | Want                                            |
# |------|--------------------------------------|-------------------------------------------------|
# | 1    | examples/todomvc                     | `keep` in the copy; the keep flavor saves JSON  |
# | 2    | examples/jsbench.roc                 | no `keep`; one line names `Random.Seed`, and    |
# |      |                                      | a second run says nothing (the same types)      |
# | 3    | examples/todomvc with its own `keep` | the copy is the app; its `keep` saves           |
# | 4    | examples/desktop/todos.roc (`keep`)  | `on .../platforms/desktop/keep.roc`; with       |
# |      |                                      | `--replace-dep main.roc ops_dev.roc`:           |
# |      |                                      | `on .../ops_keep_dev.roc`                       |
# | 5    | examples/desktop/todomvc_tpl (`ops`) | `keep` in the copy, `on .../ops_keep.roc`       |
# Cases 1 and 2 also read the `reload` message (server.mjs logs it): `nokeep` is "" for
# todomvc and names `Random.Seed` for jsbench (dev.zig `sendReload`, the D4d page reads it).
# Cases 4 and 5 (the desktop rows of flavor.zig's `table`, S5) run `boink check --dev-keep`,
# which stages the app, chooses the flavor and checks it (no host needed). The desktop
# flavor files come from `scripts/desktop.sh flavors` (`boink flavor -o`: only a change).
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
fail=0
ok() { echo "PASS dev_keep: $1"; }
bad() { echo "FAIL dev_keep: $1"; fail=1; }
dev() { # app.roc log: boink dev for one build, with a time limit
	timeout 300 "$boink" dev --roc="$roc" --server="$here/server.mjs" --max-seconds=1 "$1" >"$2" 2>&1
	grep -q 'build 1 ok' "$2" || { bad "$1: no good build"; head -40 "$2"; return 1; }
}
save() { timeout 60 node "$here/save.mjs" "$1"; }
rm -rf "$work"
mkdir -p "$work/todomvc" "$work/jsbench" "$work/own"
# Copies four levels deep: each relative path of a header gets ../../ (../../../ for jsbench).
sed 's#"\.\./#"../../../#g' examples/todomvc/app.roc >"$work/todomvc/app.roc"
sed 's#"\.\./#"../../../../#g' examples/jsbench.roc >"$work/jsbench/jsbench.roc"
sed -e 's#"\.\./#"../../../#g' -e 's/^app \[Model, init!, view\]/app [Model, init!, view, keep]/' examples/todomvc/app.roc >"$work/own/app.roc"
printf '\nkeep : Ctx.Keep(Model)\nkeep = { save: |_m| Ok("own"), load: |_text, fresh| Ok(fresh) }\n' >>"$work/own/app.roc"

# 1. todomvc: the generated `keep`, and the keep flavor calls it.
if dev "$work/todomvc/app.roc" "$work/todomvc.log"; then
	copy=$work/todomvc/.boink/app/app.roc
	if head -1 "$copy" | grep -q '^app \[Model, init!, view, keep\]' && grep -q '^keep : Ctx.Keep(Model)$' "$copy" && grep -q '^keep = { save: |m| Json.to_str_try(m)' "$copy"; then
		ok "1 todomvc: the copy exposes and defines keep"
	else bad "1 todomvc: no keep in the copy"; fi
	grep -q '^on .*/platforms/web/keep\.roc$' "$work/todomvc/.boink/app.keep" && ok "1 todomvc: keep state on keep.roc" || bad "1 todomvc: keep state $(cat "$work/todomvc/.boink/app.keep" 2>&1)"
	s=$(save "$work/todomvc/.boink/app/web/app.wasm")
	case $s in '1 {'*'"todos":'*) ok "1 todomvc: the build saves the model as JSON" ;; *) bad "1 todomvc: keep_save gave: $s" ;; esac
	m=$(cat "$work/todomvc/.boink/app/web/messages.txt" 2>/dev/null)
	[ "$m" = '{"type":"reload","build":1,"nokeep":""}' ] && ok "1 todomvc: the reload message has an empty nokeep" || bad "1 todomvc: the reload message: $m"
fi

# 2. jsbench: Random.Seed has no codec: built without keep, one line, once.
if dev "$work/jsbench/jsbench.roc" "$work/jsbench.log"; then
	n=$(grep -c 'Random\.Seed' "$work/jsbench.log")
	[ "$n" = 1 ] && grep -q '^boink dev: the model is not kept over a build: no JSON codec for `Random.Seed`' "$work/jsbench.log" \
		&& ok "2 jsbench: one line names Random.Seed" || { bad "2 jsbench: $n lines name Random.Seed"; cat "$work/jsbench.log"; }
	copy=$work/jsbench/.boink/jsbench/jsbench.roc
	! grep -qE '^keep|, keep\]|Added by boink dev' "$copy" && ok "2 jsbench: the copy has no keep" || bad "2 jsbench: keep left in the copy"
	grep -q '^off [0-9a-f]* no JSON codec for `Random.Seed`$' "$work/jsbench/.boink/jsbench.keep" && ok "2 jsbench: keep state off" || bad "2 jsbench: keep state $(cat "$work/jsbench/.boink/jsbench.keep" 2>&1)"
	s=$(save "$work/jsbench/.boink/jsbench/web/app.wasm")
	[ "$s" = "0 no keep" ] && ok "2 jsbench: the plain flavor" || bad "2 jsbench: keep_save gave: $s"
	m=$(head -1 "$work/jsbench/.boink/jsbench/web/messages.txt" 2>/dev/null)
	[ "$m" = '{"type":"reload","build":1,"nokeep":"no JSON codec for `Random.Seed`"}' ] && ok "2 jsbench: the reload message has nokeep naming Random.Seed" || bad "2 jsbench: the reload message: $m"
	if dev "$work/jsbench/jsbench.roc" "$work/jsbench2.log"; then
		! grep -q 'Random\.Seed' "$work/jsbench2.log" && ok "2 jsbench: no line for the same types" || bad "2 jsbench: the line again for the same types"
	fi
fi

# 3. An app's own keep: left as it is, and the keep flavor calls it.
if dev "$work/own/app.roc" "$work/own.log"; then
	copy=$work/own/.boink/app/app.roc
	# The copy is the app with deeper header paths (main.zig `deepen`).
	cmp -s <(sed 's#\(\.\./\)*##g' "$copy") <(sed 's#\(\.\./\)*##g' "$work/own/app.roc") && ok "3 own: the copy is the app" || bad "3 own: the copy differs from the app"
	s=$(save "$work/own/.boink/app/web/app.wasm")
	[ "$s" = "1 own" ] && ok "3 own: the app's keep saves" || bad "3 own: keep_save gave: $s"
fi
# 4 and 5. The desktop rows of the flavor table (S5).
pf=$(pwd)/platforms/desktop
BOINK=$boink timeout 120 scripts/desktop.sh flavors >"$work/flavors.log" 2>&1 || { bad "4: scripts/desktop.sh flavors"; cat "$work/flavors.log"; }
check() { # app.roc log [roc options]: boink check --dev-keep, with a time limit
	local app=$1 log=$2
	shift 2
	timeout 300 "$boink" check --roc="$roc" --dev-keep "$@" "$app" >"$log" 2>&1
}
mkdir -p "$work/desktop" "$work/desktop_dev" "$work/desktop_tpl"
for d in desktop desktop_dev; do
	sed 's#"\.\./\.\./#"../../../../#g' examples/desktop/todos.roc >"$work/$d/todos.roc"
	cp examples/desktop/tw.css "$work/$d/"
done
sed 's#"\.\./\.\./\.\./#"../../../../#g' examples/desktop/todomvc_tpl/app.roc >"$work/desktop_tpl/app.roc"
cp examples/desktop/todomvc_tpl/TodoMvc.boink "$work/desktop_tpl/"
check "$work/desktop/todos.roc" "$work/desktop.log"
grep -qx "on $pf/keep.roc" "$work/desktop/.boink/todos.keep" && ok "4 desktop todos: keep state on keep.roc" || { bad "4 desktop todos: keep state $(cat "$work/desktop/.boink/todos.keep" 2>&1)"; tail -20 "$work/desktop.log"; }
grep -q '^No errors found' "$work/desktop.log" && ok "4 desktop todos: the keep flavor checks" || { bad "4 desktop todos: roc check"; tail -20 "$work/desktop.log"; }
# todos has no `ops`, so roc check fails on ops_keep_dev: only the choice is checked here.
check "$work/desktop_dev/todos.roc" "$work/desktop_dev.log" --replace-dep "$pf/main.roc" "$pf/ops_dev.roc"
grep -qx "on $pf/ops_keep_dev.roc" "$work/desktop_dev/.boink/todos.keep" && ok "4 desktop todos: the dev flavor gives ops_keep_dev" || bad "4 desktop todos dev: keep state $(cat "$work/desktop_dev/.boink/todos.keep" 2>&1)"
check "$work/desktop_tpl/app.roc" "$work/desktop_tpl.log"
grep -qx "on $pf/ops_keep.roc" "$work/desktop_tpl/.boink/app.keep" && ok "5 desktop todomvc_tpl: keep state on ops_keep.roc" || { bad "5 desktop todomvc_tpl: keep state $(cat "$work/desktop_tpl/.boink/app.keep" 2>&1)"; tail -20 "$work/desktop_tpl.log"; }
grep -q '^keep = { save: |m| Json.to_str_try(m)' "$work/desktop_tpl/.boink/app/app.roc" && grep -q '^No errors found' "$work/desktop_tpl.log" \
	&& ok "5 desktop todomvc_tpl: the copy gets keep and checks" || { bad "5 desktop todomvc_tpl: no keep in the copy, or roc check"; tail -20 "$work/desktop_tpl.log"; }
exit $fail
