#!/usr/bin/env bash
# `boink dev` of an app with `.export` (docs/design/static-export-design.md 7.4), over HTTP: check.py has
# the cases. The app is that of ../site_export with a text in the home page. The browser's side is
# tests/e2e/dev_export.mjs (scripts/dev-web.sh).
# Usage: run.sh <boink> <roc> <work dir> (the work dir is as deep as this directory)
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
[ "$(uname -sm)" = "Linux x86_64" ] || { echo "dev_export: no export on this system"; exit 0; }
rm -rf "$work"; mkdir -p "$work"
cp -r "$here/../site_export/app" "$work/app"
printf '<div>\n\t<h1>Home</h1>\n\t<p>This text of the home page is long enough to be a static part: version ONE.</p>\n</div>\n' > "$work/app/routes/Page.boink"
exec python3 -I "$here/check.py" "$boink" "$roc" "$(cd "$work" && pwd)"
