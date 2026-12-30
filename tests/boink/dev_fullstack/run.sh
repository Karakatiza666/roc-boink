#!/usr/bin/env bash
# `boink dev` of a full-stack app (web-tooling 3.1.4). check.py has the cases, on two apps:
# | App  | What                                                                        |
# |------|-----------------------------------------------------------------------------|
# | ssr  | a copy of examples/ssr with a Build.roc that names server.roc (`answers(All)`) |
# | calc | a copy of examples/calc (level 2) with api.roc, a small server of `/api` only  | The dev server listens on --port (8900-8999);
# the app server gets a free port from the system.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root; the
# work dir is four levels deep, so each relative path of a header gets ../../).
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
work=$(cd "$work" && pwd)
cp -r examples/ssr "$work/app"
cp -r examples/calc "$work/calc"
rm -rf "$work/app/specs" "$work/app/.boink" "$work/app/dist" "$work/calc/.boink" "$work/calc/dist"
for f in app/app.roc app/server.roc calc/app.roc; do sed -i 's#"\.\./\.\./#"../../../../#g' "$work/$f"; done
cp "$here/api.roc" "$work/calc/api.roc"
# The database is outside the app directory: a file that the server writes there would be a change.
cat >"$work/app/Build.roc" <<ROC
app [build] {
	pf: platform "../../../../platforms/plugin/main.roc",
	plugin: "../../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Server

build : Build
build = Build.{
	server: Server.roc("server.roc").env([("GREETS_DB", "$work/greets.db")]),
}
ROC
cat >"$work/calc/Build.roc" <<'ROC'
app [build] {
	pf: platform "../../../../platforms/plugin/main.roc",
	plugin: "../../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Server

build : Build
build = Build.{
	server: Server.roc("api.roc").answers(Paths(["/api"])).env([("HELLO", "from Build.roc")]),
}
ROC
exec python3 -I "$here/check.py" "$boink" "$roc" "$work"
