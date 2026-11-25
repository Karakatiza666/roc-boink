#!/usr/bin/env bash
# K0b builds in the clean worktree .tmp/wt-k0b (HEAD f5a32e5). Usage: build.sh <outdir> <opt> name:src:flavor...
# Each build runs in the shared lock, in its own capped scope.
set -u
R=/home/george/dev/Karakatiza666/roc-shpadoinkle
cd $R/.tmp/wt-k0b
export TMPDIR=$R/.tmp/tmp
out=$1 opt=$2; shift 2
for a in "$@"; do
  IFS=: read -r n s fl <<< "$a"
  if flock $R/.tmp/heavy.lock systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 1500 \
     scripts/roc-build-app.sh tools/roc/roc $opt $s build/$out/$n.wasm $fl > $R/.tmp/k0b/log-$out-$n.txt 2>&1; then
    echo "ok $out $n $(stat -c %s build/$out/$n.wasm)"
  else
    echo "FAIL $out $n (rc $?)"; tail -15 $R/.tmp/k0b/log-$out-$n.txt
  fi
done
