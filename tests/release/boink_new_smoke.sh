#!/usr/bin/env bash
# boink new through curl against a local server (BN1): BOINK_RELEASE_BASE=http://127.0.0.1:PORT/
# names a directory where VERSION/urls.txt and VERSION/manifest-macos.json are the fixtures of
# tests/boink/new_cmd with their URLs moved under the GitHub download URL of VERSION. For each
# PLATFORM: `boink new` must pass, and the app must be the template with only its placeholders
# replaced (scripts/boink-new-check.py compare). A PLATFORM of the form P-routes is
# `boink new --platform=P --routes`. Then an HTML page served with 200 as urls.txt
# (base .../html/) must fail with a clear message and write nothing.
# Usage: tests/release/boink_new_smoke.sh BOINK VERSION WORK [PLATFORM...] (default: web).
# MACOS_MANIFEST=FILE serves FILE (the run's manifest-macos.json) in place of the fixture.
# Runs on Linux, macOS (the workflow macos.yml) and Windows Git Bash (boink-tool-targets.yml).
set -euo pipefail
boink=$1 version=$2 w=$3
shift 3
platforms=${*:-web}
root=$(cd "$(dirname "$0")/../.." && pwd)
py=$(command -v python3 || command -v python)
# lim SECONDS CMD...: a time limit (macOS has no timeout(1)).
lim() { if command -v timeout > /dev/null; then timeout "$@"; else perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$@"; fi; }
rm -rf "$w"
mkdir -p "$w/serve/$version" "$w/serve/html/$version"
gh=https://github.com/Karakatiza666/roc-boink/releases/download/$version
sed "s#https://example.invalid/0.0.0#$gh#" "$root/tests/boink/new_cmd/urls.txt" > "$w/serve/$version/urls.txt"
if [ -n "${MACOS_MANIFEST:-}" ]; then
  cp "$MACOS_MANIFEST" "$w/serve/$version/manifest-macos.json"
else
  sed "s#https://example.invalid/0.0.0#$gh#" "$root/tests/boink/new_cmd/manifest-macos.json" > "$w/serve/$version/manifest-macos.json"
fi
printf '<!DOCTYPE html>\n<html lang="en">\n<head><title>Not Found</title></head>\n</html>\n' > "$w/serve/html/$version/urls.txt"
"$py" -I -c '
import functools, http.server, os, sys, threading
h = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1])
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), h)
open(sys.argv[2] + ".new", "w").write(str(s.server_address[1]))
os.replace(sys.argv[2] + ".new", sys.argv[2])
threading.Timer(300, s.shutdown).start()
s.serve_forever()
' "$w/serve" "$w/port" 2> "$w/server.log" &
server=$!
trap 'kill $server 2> /dev/null || true' EXIT
for _ in $(seq 100); do [ -f "$w/port" ] && break; sleep 0.1; done
[ -f "$w/port" ] || { echo "boink_new_smoke: the local server wrote no port in 10 s" >&2; cat "$w/server.log" >&2; exit 1; }
port=$(cat "$w/port")
fail=0
for p in $platforms; do
  list=$w/serve/$version/urls.txt
  [ "$p" != macos ] || list=$w/serve/$version/manifest-macos.json
  args=(--platform="${p%-routes}")
  [ "$p" = "${p%-routes}" ] || args+=(--routes)
  if BOINK_RELEASE_BASE=http://127.0.0.1:$port/ lim 120 "$boink" new "$w/app-$p" "${args[@]}"; then
    "$py" -I "$root/scripts/boink-new-check.py" compare "$root/templates/new/$p" "$w/app-$p" "$list" || fail=1
    head -5 "$w/app-$p/src/app.roc"
  else
    echo "boink_new_smoke: FAIL: boink new --platform=$p through curl"; fail=1
  fi
done
if msg=$(BOINK_RELEASE_BASE=http://127.0.0.1:$port/html/ lim 120 "$boink" new "$w/app-html" 2>&1); then
  echo "boink_new_smoke: FAIL: an HTML page as urls.txt made an app"; fail=1
fi
echo "$msg"
case $msg in *"not the URL list of the release"* | *"is not a urls.txt"* | *"has no \`name url\` row"*) ;; *) echo "boink_new_smoke: FAIL: no clear message for an HTML page"; fail=1 ;; esac
[ ! -e "$w/app-html" ] || { echo "boink_new_smoke: FAIL: the HTML page wrote $w/app-html"; fail=1; }
[ $fail = 0 ] && echo "boink_new_smoke: passed ($platforms through curl; an HTML page fails)"
exit $fail
