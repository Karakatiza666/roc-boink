#!/usr/bin/env bash
# `boink dev` on a web app with no Node on PATH, on the machine it runs on: Linux, macOS or
# Windows in Git Bash (scripts/boink-tool-smoke.sh, scripts/release-macos.sh boink-archive).
#
#   scripts/boink-dev-smoke.sh BOINK ROC WORK
#
# It starts `boink dev` on a copy of examples/todomvc, reads the URL line from stderr, gets
# `/`, the runtime, the dev client and the event stream with curl, and waits for boink to end
# by itself (--max-seconds): that stops the server, with its accept blocked. boink is stopped
# by its PID when it does not end. The build may fail (no web host in a fresh checkout): the
# server answers all the same. WORK is a new scratch directory under the repository.
# Every wait has a deadline. No GNU-only tool (macOS has no timeout(1) and no realpath -m).
set -uo pipefail
[ $# -eq 3 ] || { echo "usage: $0 BOINK ROC WORK" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
abs() { echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"; }
boink=$(abs "$1"); roc=$(abs "$2"); work=$3
win=; case "$(uname -s)" in MINGW* | MSYS* | CYGWIN*) win=1 ;; esac
# A path for a native program: Windows form under Git Bash.
nat() { if [ -n "$win" ]; then cygpath -w "$1"; else echo "$1"; fi; }
py=$(command -v python3 || command -v python)
curl=$(command -v curl) || { echo "FAIL: no curl"; exit 1; }
rm -rf "${work:?}"; mkdir -p "$work/home" "$work/tmp"
work=$(cd "$work" && pwd)
pid=
trap '[ -z "$pid" ] || kill "$pid" 2>/dev/null' EXIT
die() { echo "FAIL: boink dev: $*"; [ ! -f "$work/dev.log" ] || tail -30 "$work/dev.log"; exit 1; }

app=$work/todomvc
cp -r "$root/examples/todomvc" "$app"; rm -rf "$app/.boink"
"$py" -I -c 'import os, sys
p, up = sys.argv[1], os.path.relpath(sys.argv[2], sys.argv[3]).replace(os.sep, "/") + "/"
s = open(p, "rb").read().replace(b"\"../../", b"\"" + up.encode())
open(p, "wb").write(s)' "$app/app.roc" "$root" "$app" || die "the paths of app.roc were not rewritten"

# PATH without every directory that holds node.
nonode=
IFS=: read -r -a dirs <<<"$PATH"
for d in "${dirs[@]}"; do
  [ -n "$d" ] || continue
  if [ -e "$d/node" ] || [ -e "$d/node.exe" ] || [ -e "$d/node.cmd" ]; then continue; fi
  nonode=${nonode:+$nonode:}$d
done
if (PATH=$nonode; command -v node >/dev/null); then die "node is still on PATH"; fi

max=20
h=$(nat "$work/home")
# From the repository root: the server files of a path platform are found there.
cd "$root" || exit 1
env -u NODE PATH="$nonode" HOME="$h" USERPROFILE="$h" XDG_CACHE_HOME="$h" TMPDIR="$work/tmp" \
  "$boink" dev --port=0 --max-seconds=$max --roc="$(nat "$roc")" "$(nat "$app/app.roc")" >"$work/dev.log" 2>&1 &
pid=$!

# wait_for SECONDS COMMAND...: until the command succeeds; fails when boink has ended.
wait_for() {
  local end=$((SECONDS + $1)); shift
  until "$@"; do
    [ $SECONDS -lt $end ] && kill -0 "$pid" 2>/dev/null || return 1
    sleep 0.2
  done
}
url_line() { url=$(sed -n 's|^boink dev: \(http://127\.0\.0\.1:[0-9]*\)/ (watching .*|\1|p' "$work/dev.log" | head -1); [ -n "$url" ]; }
# get PATH FILE: a 200 answer into FILE.
get() { [ "$("$curl" -s --noproxy '*' --max-time 10 -o "$2" -w '%{http_code}' "$url$1")" = 200 ]; }
url=
wait_for 60 url_line || die "no URL line"
echo "boink dev at $url"
get / "$work/index.html" || die "GET / did not answer 200"
grep -Eq '/__boink/dev\.js|boink dev: building' "$work/index.html" || die "GET / is neither the shell nor the building page"
# 503 until the server directory is known.
wait_for 120 get /_boink/runtime.js "$work/runtime.js" || die "GET /_boink/runtime.js did not answer 200"
grep -q 'boink-dev-keep' "$work/runtime.js" || die "runtime.js has no keep line"
get /__boink/dev.js "$work/dev.js" || die "GET /__boink/dev.js did not answer 200"
cmp "$work/dev.js" platforms/web/www/dev-client.js || die "dev.js is not dev-client.js"
"$curl" -s -N --noproxy '*' --max-time 3 "$url/__boink/events" >"$work/events"
grep -q '^event: hello' "$work/events" || die "the event stream sent no hello"

# The first build, then --max-seconds, then the end of the server.
ended() { ! kill -0 "$pid" 2>/dev/null; }
end=$((SECONDS + max + 240))
until ended; do
  [ $SECONDS -lt $end ] || die "did not end by --max-seconds=$max (killed by PID $pid)"
  sleep 0.5
done
wait "$pid"; code=$?
pid=
[ $code = 0 ] || die "exit $code"
grep -q "boink dev: stopped after $max s" "$work/dev.log" || die "no 'stopped after $max s' line"
echo "PASS boink-dev-smoke: /, runtime.js, dev.js, hello; ended by --max-seconds; no node on PATH"
