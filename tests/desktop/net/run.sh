#!/bin/sh
# zig build desktop-test-net: start the local servers (servers.py, plain and TLS, with a
# self-signed certificate made now), run the wire tests, then the KeyUpdate case against
# `openssl s_server` (required: the case must pass). Every process has a time limit; the servers are
# killed at the end. usage: run.sh <net-wire test binary>
set -u
BIN=$1
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
DIR=$ROOT/.tmp/net-test.$$
mkdir -p "$DIR" "$ROOT/.tmp/tmp"
export TMPDIR="$ROOT/.tmp/tmp"
PIDS=""
cleanup() {
	for p in $PIDS; do kill "$p" 2>/dev/null; done
	wait 2>/dev/null
	rm -rf "$DIR"
}
trap cleanup EXIT INT TERM

timeout 30 openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 \
	-subj /CN=localhost -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
	-keyout "$DIR/key.pem" -out "$DIR/cert.pem" >/dev/null 2>&1 || { echo "[net] openssl req failed"; exit 1; }

start() { # name mode [tls]
	if [ "${3:-}" = tls ]; then
		timeout 300 python3 -I "$HERE/servers.py" "$2" "$DIR/$1.port" "$DIR/cert.pem" "$DIR/key.pem" &
	else
		timeout 300 python3 -I "$HERE/servers.py" "$2" "$DIR/$1.port" &
	fi
	PIDS="$PIDS $!"
}
start http http
start https http tls
start ws ws
start wss ws tls
for f in http https ws wss; do
	i=0
	while [ ! -f "$DIR/$f.port" ]; do
		i=$((i + 1))
		[ $i -gt 100 ] && { echo "[net] server $f did not start"; exit 1; }
		sleep 0.1
	done
done

NET_HTTP=$(cat "$DIR/http.port") NET_HTTPS=$(cat "$DIR/https.port") NET_WS=$(cat "$DIR/ws.port") \
	NET_WSS=$(cat "$DIR/wss.port") NET_CA="$DIR/cert.pem" timeout 300 "$BIN"
rc=$?
[ $rc -ne 0 ] && { echo "[net] wire tests failed ($rc)"; exit $rc; }

if command -v openssl >/dev/null 2>&1; then
	KU=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
	( sleep 1.5; printf 'from-server-1\n'; sleep 0.5; printf 'K\n'; sleep 0.3; printf 'from-server-2\n'
	  sleep 6; printf 'Q\n' ) |
		timeout 20 openssl s_server -accept "$KU" -naccept 1 -msg -cert "$DIR/cert.pem" -key "$DIR/key.pem" -tls1_3 > "$DIR/s_server.log" 2>&1 &
	PIDS="$PIDS $!"
	sleep 0.5
	NET_ONLY=keyupdate NET_KU=$KU NET_KU_LOG="$DIR/s_server.log" timeout 30 "$BIN"
	rc=$?
	echo "[net] s_server: $(grep -ciE 'bad record mac|decryption failed' "$DIR/s_server.log") decryption failures logged"
	[ $rc -ne 0 ] && { echo "[net] KeyUpdate test failed ($rc)"; exit $rc; }
else
	echo "[net] openssl not found: the KeyUpdate test cannot run"
	exit 1
fi
exit 0
