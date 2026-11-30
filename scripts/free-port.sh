#!/usr/bin/env bash
# Free ports for the test steps that start a server (CI3: a fixed port that another run
# holds failed a step, or worse, tested against the other server).
#   free-port.sh [COUNT [BASE]]   print the first P >= BASE (default 8790) such that the COUNT
#                                 (default 1) ports P..P+COUNT-1 on 127.0.0.1 are all free;
#                                 BASE `auto` starts at a random port in 20000..29899, away from
#                                 the fixed 8788..8798 that runs on older bases still take (a pick
#                                 there lost the bind to such a run) and below the ephemeral range
#   free-port.sh --check P [COUNT] exit 1 with "port N is in use (pid ...)" if one of them is held
# Racy by nature (a port can be taken between the probe and the server's bind); the servers
# still report a failed bind.
set -u
holder() { # port: " (pid N)" when ss can name the holder, else nothing
  local p
  p=$(ss -ltnpH "sport = :$1" 2>/dev/null | grep -o 'pid=[0-9]*' | head -n1 | cut -d= -f2)
  [ -n "$p" ] && printf ' (pid %s)' "$p"
  return 0
}
probe() { # port: succeeds when nothing listens on it (a bind test, as the servers do)
  node -e 'const s=require("net").createServer();s.on("error",()=>process.exit(1));s.listen(+process.argv[1],"127.0.0.1",()=>s.close(()=>process.exit(0)))' "$1"
}
if [ "${1:-}" = --check ]; then
  p=$2 n=${3:-1}
  for ((i = 0; i < n; i++)); do
    probe $((p + i)) || { echo "port $((p + i)) is in use$(holder $((p + i)))" >&2; exit 1; }
  done
  exit 0
fi
n=${1:-1} p=${2:-8790}
[ "$p" = auto ] && p=$((20000 + RANDOM % 9900))
base=$p
for ((try = 0; try < 200; try++, p++)); do
  ok=1
  for ((i = 0; i < n; i++)); do probe $((p + i)) || { ok=0; break; }; done
  [ $ok = 1 ] && { echo "$p"; exit 0; }
done
echo "no free run of $n ports from $base" >&2
exit 1
