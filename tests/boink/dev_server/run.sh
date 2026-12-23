#!/usr/bin/env bash
# platforms/web/www/dev.mjs before its first build and on bad URLs (server.mjs): it answers and keeps running.
# Usage (scripts/boink-test.sh): run.sh BOINK ROC WORK
set -u
here=$(cd "$(dirname "$0")" && pwd)
timeout 60 node "$here/server.mjs" "$here/../../../platforms/web/www/dev.mjs" "$3"
