#!/usr/bin/env bash
# Can another Roc compiler build our apps? The cheap decisive test before a pin move (the
# full one is scripts/nightly-compat.sh).
#
#   scripts/roc-nightly-probe.sh COMPILER     COMPILER: the path of a `roc` binary
#
# It builds at --opt=speed:
#   1. the reduced app below;
#   2. examples/tables_l3/app.roc, examples/stress_l3/app.roc and examples/todomvc_l3/app.roc.
# Roc from nightly-2026-11-20-3b29392 on does not end post-check `lambda_solve` on these when
# `Ctx.zoom`'s closures capture the whole zoom record (bug 10, roc-lang/roc#13686; packages/core
# captures its fields since RN1b). Per nightly results: docs/gpu/roc-compiler-bugs.md,
# "Nightlies after f25da45". It checks --opt=speed only (lambda-set specialization, the
# lowering that the repo uses everywhere, scripts/roc-env.sh): the Boxy lowering, roc's
# default for --opt=size and --opt=dev, crashes on nightly-2026-11-27-f79ae91 and later
# (bugs 11 to 13).
#
# It copies the tracked packages/, platforms/ and examples/ to .tmp/roc-nightly-probe/, moves
# the `roc:` pins there to the compiler's version, and builds each app at --opt=speed with a
# 60 s limit. Everything runs through scripts/job.sh: the web host (medium), the builds (one
# heavy job). Exit code: 0 every app was built, 1 one was not, 2 the setup failed.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
W=$ROOT/.tmp/roc-nightly-probe

if [ "${1:-}" = --inner ]; then
	roc=$2
	cd "$W/tree" || exit 2
	bad=0
	for app in reduced.roc counter_l3/app.roc tables_l3/app.roc stress_l3/app.roc todomvc_l3/app.roc; do
		rm -f "$W/out.wasm"
		t0=$(date +%s)
		timeout 60 "$roc" build -j1 --no-cache --opt=speed --target=wasm32 --wasm-stack-size=1048576 \
			--output="$W/out.wasm" "examples/$app" > "$W/${app//\//-}.log" 2>&1
		rc=$?
		# roc exits 2 on warnings only.
		if [ -f "$W/out.wasm" ] && { [ $rc -eq 0 ] || [ $rc -eq 2 ]; }; then
			what=ok
		else
			what=FAIL
			bad=1
		fi
		[ $rc -ne 124 ] || what="FAIL (killed after 60 s)"
		echo "$what examples/$app: exit $rc, $(($(date +%s) - t0)) s"
	done
	exit $bad
fi

[ $# -eq 1 ] && [ -x "$1" ] || { sed -n '2,/^set -u/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2; }
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
version=$("$roc" version | sed 's/.* //')
[ -n "$version" ] || { echo "roc-nightly-probe: $roc version gave nothing" >&2; exit 2; }
echo "compiler: $version ($roc)"

rm -rf "$W"
mkdir -p "$W/tree"
scripts/job.sh medium --timeout 600 -- tools/zig/zig build host || { echo "roc-nightly-probe: zig build host failed" >&2; exit 2; }
git ls-files -z packages platforms examples | tar -c --null -T - -f - | tar -x -C "$W/tree" || exit 2
mkdir -p "$W/tree/platforms/web"
cp -r platforms/web/targets "$W/tree/platforms/web/" || exit 2
find "$W/tree" -name '*.roc' -exec sed -i "s/roc: *\"nightly-[0-9a-z-]*\"/roc: \"$version\"/" {} +
cat > "$W/tree/examples/reduced.roc" <<'E'
app [Model, main] {
	pf: platform "../platforms/web/main.roc",
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
}
import html.Html exposing [attr, attr_of, class, class_of, each, el, on_click, show, text, text_of]
import core.App
import core.Lens
Row : { id : Str, n : I64 }
Model : { rows : List(Row), next : U64, nest : Bool }
main = App.{ init!, view }
init! = |_, _| { rows: [], next: 3, nest: False }
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
row_view =
	el(
		"tr",
		[class_of(|r| if r.n > 0 "pos" else "zero")],
		[
		],
	)
view =
	el(
		"div",
		[],
		[
			el("ul", [], [each(rows_lens, |r| r.id, el("li", [], [text_of(|r| r.id)]))]),
		],
	)
E
scripts/job.sh heavy --timeout 600 --peak -- "$ROOT/scripts/roc-nightly-probe.sh" --inner "$roc"
