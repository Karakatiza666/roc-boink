#!/usr/bin/env bash
# `server` and `apps` of Build.roc (packages/plugin, zig/boink/src/project.zig): boink builds the
# plugin runner of an app and checks the values. `boink emit --app=` of a file that no plugin claims
# loads Build.roc and exits 4, so no app is built.
#
# | Case    | Build.roc                                  | Result                    |
# |---------|--------------------------------------------|---------------------------|
# | good    | a server with paths, env and output; apps  | exit 4, no message        |
# | file    | a server file that is not an app           | SERVER FILE at `server:`  |
# | prefix  | a prefix under the base's `_boink`         | SERVER PATH               |
# | output  | the server program in `www/`               | SERVER PATH               |
# | apps    | an app that does not exist                 | PROJECT APP at `apps:`    |
#
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
repo=$(cd "$(dirname "$0")/../../.." && pwd)
fail=0
bad() { echo "FAIL build_server_field: $*"; fail=1; }
rm -rf "$work"; mkdir -p "$work/shop"
work=$(cd "$work" && pwd)
pf=$(realpath --relative-to="$work" "$repo/platforms/plugin/main.roc")
api=$(realpath --relative-to="$work" "$repo/packages/plugin/main.roc")
for f in app.roc server.roc shop/app.roc; do echo 'app [main!] {}' > "$work/$f"; done
echo 'module [x]' > "$work/mod.roc"

# check CASE FIELDS WANT_EXIT [TEXT...]: emit with a Build.roc that has FIELDS.
check() {
	local c=$1 fields=$2 want=$3 rc
	shift 3
	cat > "$work/Build.roc" <<ROC
app [build] {
	pf: platform "$pf",
	plugin: "$api",
}

import plugin.Build
import plugin.Server
import plugin.Web

build : Build
build = Build.{
	web: Web.site("dist").base("/docs"),
	$fields,
}
ROC
	(cd "$work" && timeout 600 "$boink" emit --roc="$roc" --app=app.roc Nothing > "$work/$c.log" 2>&1)
	rc=$?
	[ "$rc" = "$want" ] || { bad "$c: exit $rc, not $want"; tail -20 "$work/$c.log"; return; }
	for text in "$@"; do
		grep -qF -- "$text" "$work/$c.log" || { bad "$c: no '$text'"; tail -20 "$work/$c.log"; return; }
	done
	echo "ok   $c"
}

check good 'server: Server.roc("server.roc").answers(Paths(["/api"])).env([("A", "1")]).output("build/s"),
	apps: ["shop/app.roc"]' 4 'no plugin of app.roc claims Nothing'
grep -q '──' "$work/good.log" && bad "good: a message"
check file 'server: Server.roc("mod.roc")' 1 'SERVER FILE' 'Build.roc:13:2' 'is not a Roc app'
check prefix 'server: Server.roc("server.roc").answers(Paths(["/docs/_boink"]))' 1 'SERVER PATH' 'which boink answers itself'
check output 'server: Server.roc("server.roc").output("www/server")' 1 'SERVER PATH' 'is inside `www`'
check apps 'apps: ["shop/app.roc", "admin/app.roc"]' 1 'PROJECT APP' 'Build.roc:13:2' '`admin/app.roc`'
exit $fail
