#!/usr/bin/env bash
# FL1 F5 (.tmp/design/fl1b-tree-shaking.md 7): boink's check of a macOS app without template
# ops. Usage: run.sh <boink> <roc> <work dir>.
#   1. app.roc (no .boink beside it, `main = App.{ init!, view }`): `boink check` and
#      `boink build` exit 1 with exactly messages.txt at the `main =` line, and roc does not
#      run (ROC names a missing file, so a roc run would say "cannot run");
#   2. the same app with `ops` written by hand (an L3 app): `boink check` passes;
#   3. the same app with a .boink file beside it: boink's check does not stop it (the
#      template's errors, if any, are roc's and the generator's).
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$case/../../.." && pwd)
rm -rf "$work"
mkdir -p "$work/a" "$work/b"
# The case's paths, relative to the work directory.
rel=$(realpath --relative-to="$work/a" "$root")
sed "s#\"\.\./\.\./\.\./#\"$rel/#" "$case/app.roc" > "$work/a/app.roc"
fail=0
for sub in check build; do
	got=$(cd "$work/a" && timeout 20 "$boink" "$sub" --roc=/nonexistent/roc app.roc 2>&1)
	status=$?
	[ $status -eq 1 ] || { echo "boink $sub: exit $status, want 1"; fail=1; }
	if ! diff -u "$case/messages.txt" <(printf '%s\n' "$got"); then echo "boink $sub: messages differ"; fail=1; fi
done
# 2. `ops` by hand.
sed -e 's/^main = App.{ init!, view }$/main = App.{ init!, view, ops }/' -e 's/^import core.Ctx$/import core.Ctx\nimport core.Template/' "$work/a/app.roc" > "$work/b/app.roc"
cat >> "$work/b/app.roc" <<'EOF'

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
EOF
out=$(cd "$work/b" && timeout 300 "$boink" check --roc="$roc" app.roc 2>&1)
status=$?
if [ $status -eq 0 ] && printf '%s\n' "$out" | grep -q '^No errors found'; then
	echo "ok   ops by hand: boink check passes"
else
	echo "FAIL ops by hand: exit $status"; printf '%s\n' "$out" | head -30; fail=1
fi
# 3. A .boink file in the directory: not this check's to refuse.
cp "$work/a/app.roc" "$work/a/Empty.boink"
printf '<script>\n</script>\n' > "$work/a/Empty.boink"
got=$(cd "$work/a" && timeout 20 "$boink" check --roc=/nonexistent/roc app.roc 2>&1)
if printf '%s\n' "$got" | grep -q 'NO TEMPLATE'; then echo "FAIL with a .boink file: boink's check stopped it"; fail=1; else echo "ok   with a .boink file: not refused"; fi
exit $fail
