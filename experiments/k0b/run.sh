#!/usr/bin/env bash
# Serve build/<dir> of the worktree on <port> and run drive.mjs for each "app[:plan]".
# Usage: run.sh <dir> <port> app[:plan]...
set -u
W=/home/george/dev/Karakatiza666/roc-shpadoinkle/.tmp/wt-k0b
cd $W
dir=$1 port=$2; shift 2
export TMPDIR=/home/george/dev/Karakatiza666/roc-shpadoinkle/.tmp/tmp
pw=$W/tools/playwright/node_modules
export PLAYWRIGHT_BROWSERS_PATH=$W/tools/ms-playwright BOINK_PLAYWRIGHT=$pw/playwright/index.mjs
node platforms/web/www/serve.mjs $port $dir >/dev/null 2>&1 &
s=$!
trap 'kill $s 2>/dev/null' EXIT
for _ in $(seq 100); do curl -sf -o /dev/null "http://127.0.0.1:$port/counter/" && break; sleep 0.1; done
for a in "$@"; do
  app=${a%%:*} plan=${a#*:}; [ "$plan" = "$a" ] && plan=$app
  timeout 300 node ../k0/drive.mjs "http://127.0.0.1:$port" "$app" "$plan" || echo "{\"app\":\"$app\",\"fail\":true}"
done
