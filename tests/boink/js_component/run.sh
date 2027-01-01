#!/usr/bin/env bash
# The messages of a component of a `.js` file (docs/TEMPLATES_DESIGN.md "JavaScript components"). Each case is
# the files of `file` and one `<script>` import with its markup; messages.txt has what boink says for all. The
# app of tests/e2e/js_component.mjs is in app/. Usage: run.sh <boink> <roc> <work dir>. BLESS=1 writes messages.txt.
set -u
boink=$1 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"; mkdir -p "$work"
n=0 at=
# file NAME TEXT: a file of the next case.
file() { [ -n "$at" ] || { n=$((n + 1)); at=$work/$n; mkdir -p "$at"; }; printf '%s\n' "$2" > "$at/$1"; }
# case_ NAME MARKUP [TARGET]: boink's words for `Page.boink`.
case_() {
  { printf '<script lang="roc">\n%s\nModel : { n : U64, s : Str }\n</script>\n\n<main>\n%s\n</main>\n' "${imports-import Chart}" "$2"; } > "$at/Page.boink"
  { echo "== $1"; (cd "$at" && timeout 20 "$boink" emit "--target=${3:-html}" Page.boink 2>&1 >/dev/null); echo "exit $?"; } >> "$work/messages.got"
  at= ; unset imports
}
good='export default (node, props, send) => ({});'

file Chart.js "$good"; file Chart.boink '<p></p>'
case_ 'Chart.js beside Chart.boink' '<Chart n={n} />'
file Chart.js "$good"; file Chart.ts "$good"
case_ 'Chart.js beside Chart.ts' '<Chart n={n} />'
file Chart.ts "$good"
imports='' case_ 'no import of a .ts file' '<Chart n={n} />'
file Chart.js "$good"; file Chart.roc 'Chart :: [].{}'
case_ 'Chart.js beside Chart.roc: the import is the Roc module' '<p>{n}</p>'
file Chart.js "$good"
imports='' case_ 'no import' '<Chart n={n} />'
file Chart.js "$good"
imports='import Chart as C' case_ 'an import with another name' '<C />'
file Chart.js "$good"
case_ 'an import that nothing uses' '<p>{n}</p>'
file Chart.js "const chart = 1;
export const draw = () => {};
// export default 'my-chart';"
case_ 'no default export' '<Chart />'
file Chart.js 'export default class extends HTMLElement {}'
case_ 'a class' '<Chart />'
file Chart.js 'export default { update() {} };'
case_ 'an object' '<Chart />'
file Chart.js "export default 'chart';"
case_ 'a tag without a hyphen' '<Chart />'
file Chart.js "export default 'My-Chart';"
case_ 'a tag with a capital letter' '<Chart />'
file Chart.js "import uPlot from 'uplot';
$good"
case_ 'a package' '<Chart />'
file Chart.js "const lib = () => import('@acme/lib');
$good"
case_ 'a package, by a call' '<Chart />'
file Chart.js "export { default } from './other.js';"
case_ 'another file' '<Chart />'
file main.roc 'package [Page] {}'; file Chart.js "$good"
case_ 'a package of templates: its own file (no message)' '<Chart />'
file main.roc 'package [Page] {}'
imports='import Chart' case_ 'a package of templates: no file of the import' '<p>{n}</p>'
file Chart.js "$good"
imports='import Chart
import Spark' case_ 'an app: an import of no file goes to roc (no message)' '<Chart />'
file Chart.js "$good"
case_ 'a handler and a bind of one name' '<Chart bind:n={n} onn={|v| n = v} />'
file Chart.js "$good"
case_ 'a handler name with a capital letter' '<Chart onItemPicked={|_| n = 1} />'
file Chart.js "$good"
case_ 'a bind that is a prop too' '<Chart n={n} bind:n={n} />'
file Chart.js "$good"
case_ 'a name that is no field' '<Chart help-text="a" />'
file Chart.js "$good"
case_ 'a text with a hole' '<Chart s="a {s}" />'
file Chart.js "$good"
case_ 'a bind of a value' '<Chart bind:n={n + 1} />'
file Chart.js "$good"
case_ 'a bind with no path' '<Chart bind:n />'
file Chart.js "$good"
case_ 'a name that the template does not have' '<Chart n={m} />'
file Chart.js "export default 'my-chart';"
case_ 'Blitz: the content' '<Chart><p>{n}</p></Chart>' blitz
file Chart.js "$good"
case_ 'Blitz: no content' '<Chart n={n}> </Chart>' blitz
file Chart.js "/* export default 'not-this'; */
const s = \`
export default 'not-this';
\`;
import.meta.url; ({ import: 1 }).import;
export default 'my-chart'"
case_ 'the text is found, and nothing else (no message)' '<Chart bind:value={s} help-text="a" onmy-change={|v| s = v}>{n}</Chart>'
grep -q 'View.el("my-chart"' <(cd "$work/$n" && "$boink" emit Page.boink) || { echo 'js_component: no <my-chart>'; exit 1; }

[ -z "${BLESS:-}" ] || cp "$work/messages.got" "$here/messages.txt"
diff -u "$here/messages.txt" "$work/messages.got" || { echo "js_component: messages.txt differs"; exit 1; }
