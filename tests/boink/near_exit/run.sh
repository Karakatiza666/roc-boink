#!/usr/bin/env bash
# The exit of `boink check` with NEAR NAME (docs/SCRIPT_MODULE_DESIGN.md 3.4), and the
# package rule: a package's `<script public>` is for its consumers.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root;
# the work dir is .tmp/boink-test/near_exit).
set -u
boink=$1 roc=$2 work=$3
root=$(pwd)
fail=0
# header DIR: the app header of `DIR/app.roc`, its platform and packages from the repo root.
rel() { realpath --relative-to="$1" "$root"; }
app() { # dir import-line init-body [package path]
  local r; r=$(rel "$1")
  {
    echo 'app [Model, main] {'
    echo "	pf: platform \"$r/platforms/web/main.roc\","
    echo "	core: \"$r/packages/core/main.roc\","
    echo "	html: \"$r/packages/html/main.roc\","
    [ -n "${4:-}" ] && echo "	ui: \"$4\","
    echo '}'
    printf '\nimport core.App\nimport core.View\nimport core.Ctx\nimport core.Template\n%s\n' "$2"
    printf '\nModel : { n : U64 }\n\nmain = App.{ init!, view }\n'
    printf '\ninit! : Str, Ctx(Model) => Model\ninit! = |_flags, _ctx| { n: %s }\n' "$3"
    printf '\nview : View(Model)\nview = View.text("x")\n'
  } >"$1/app.roc"
}
# A component package with a public `init!` that the app does not use.
package() { # dir
  mkdir -p "$1"
  local r; r=$(rel "$1")
  printf 'package\n\t[Card]\n\t{\n\t\tcore: "%s/packages/core/main.roc",\n\t\thtml: "%s/packages/html/main.roc",\n\t}\n' "$r" "$r" >"$1/main.roc"
  cat >"$1/Card.boink" <<'T'
<script lang="roc" component>
Props : {}
</script>

<script public lang="roc">
size : U64
size = 1

init! : U64 => U64
init! = |n| n
</script>

<p>card</p>
T
}
# A routed app whose page has a `gaurd` in the private or the public script.
routed() { # dir private|public
  local r tag=; r=$(rel "$1")
  [ "$2" = public ] && tag='public '
  mkdir -p "$1/routes"
  printf '<script %slang="roc">\ngaurd = 1\n</script>\n\n<p>page</p>\n' "$tag" >"$1/routes/Page.boink"
  cat >"$1/app.roc" <<T
app [Model, main] {
	core: "$r/packages/core/main.roc",
	html: "$r/packages/html/main.roc",
	pf: platform "$r/platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Route
import Routes

Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
T
}
# run NAME DIR FILE WANT-EXIT near|silent [check args]
run() {
  local out status said=silent
  out=$(cd "$2" && timeout 300 "$boink" check --roc="$roc" "$3" 2>&1); status=$?
  printf '%s\n' "$out" | grep -q 'NEAR NAME' && said=near
  if [ $status -eq "$4" ] && [ $said = "$5" ]; then echo "PASS near_exit: $1"; else
    echo "FAIL near_exit: $1: exit $status ($said), want $4 ($5)"; printf '%s\n' "$out" | head -20; fail=1
  fi
}
mkdir -p "$work/in" "$work/out/app" "$work/form"
package "$work/in/ui"
app "$work/in" 'import ui.Card' Card.size ./ui/main.roc
run "a package in the app directory" "$work/in" app.roc 0 silent
run "a package checked by itself" "$work/in/ui" main.roc 0 silent
package "$work/out/ui"
app "$work/out/app" 'import ui.Card' Card.size ../ui/main.roc
run "a package outside the app directory" "$work/out/app" app.roc 0 silent
for v in private public; do
  routed "$work/$v" $v
  run "a $v gaurd" "$work/$v" app.roc 2 near
done
# `boink build` goes on (--check: the check stage, with no host).
out=$(cd "$work/private" && timeout 300 "$boink" build --check --roc="$roc" app.roc 2>&1); status=$?
if [ $status -eq 0 ] && printf '%s\n' "$out" | grep -q 'NEAR NAME'; then echo "PASS near_exit: build goes on"; else
  echo "FAIL near_exit: build: exit $status"; printf '%s\n' "$out" | head -20; fail=1
fi
rm -f "$work/private/app"
# Another warning of boink keeps exit 0.
cp "$root/tests/boink/warn_form_state/Bad.boink" "$work/form/P.boink"
app "$work/form" 'import P
import core.Form' '1'
sed -i 's/^Model : .*/Model : P.Model/; s/^init! = .*/init! = |_flags, _ctx| { signup: Form.new({ name: "" }) }/; s/^view = .*/view = P.view/' "$work/form/app.roc"
out=$(cd "$work/form" && timeout 300 "$boink" check --roc="$roc" app.roc 2>&1); status=$?
if [ $status -eq 0 ] && printf '%s\n' "$out" | grep -q 'FORM STATE'; then echo "PASS near_exit: FORM STATE alone"; else
  echo "FAIL near_exit: FORM STATE: exit $status, want 0"; printf '%s\n' "$out" | head -30; fail=1
fi
exit $fail
