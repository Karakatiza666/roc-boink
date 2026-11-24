#!/bin/sh
# The wire tests of the desktop host's HTTP and WebSocket clients (milestone M4; the port
# of tests/dvui/net/run.sh): start the local servers of tests/dvui/net/servers.py (HTTP,
# HTTPS, ws, wss) with a test CA and a leaf certificate made now, then run the host's
# `hostio::net_tests` (cargo test, one thread) with their ports. No external network.
# Every process has a time limit; the servers are killed at the end.
#
#   run.sh CARGO
set -u
CARGO=$1
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
DIR=$ROOT/.tmp/desktop-net.$$
mkdir -p "$DIR" "$ROOT/.tmp/tmp"
export TMPDIR="$ROOT/.tmp/tmp"
PIDS=""
cleanup() {
	for p in $PIDS; do kill "$p" 2>/dev/null; done
	wait 2>/dev/null
	rm -rf "$DIR"
}
trap cleanup EXIT INT TERM

ossl() { timeout 30 openssl "$@" > /dev/null 2>&1 || { echo "[net] openssl $1 failed"; exit 1; }; }
ossl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 -subj /CN=boink-test-ca \
	-addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" \
	-keyout "$DIR/ca.key" -out "$DIR/ca.pem"
ossl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj /CN=localhost -keyout "$DIR/key.pem" -out "$DIR/leaf.csr"
printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\n' > "$DIR/leaf.ext"
ossl x509 -req -in "$DIR/leaf.csr" -CA "$DIR/ca.pem" -CAkey "$DIR/ca.key" -CAcreateserial -days 2 -extfile "$DIR/leaf.ext" -out "$DIR/cert.pem"

SERVERS=$ROOT/tests/dvui/net/servers.py
start() { # name mode [tls]
	if [ "${3:-}" = tls ]; then
		timeout 300 python3 -I "$SERVERS" "$2" "$DIR/$1.port" "$DIR/cert.pem" "$DIR/key.pem" &
	else
		timeout 300 python3 -I "$SERVERS" "$2" "$DIR/$1.port" &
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

cd "$ROOT/platforms/desktop/host" || exit 1
NET_HTTP=$(cat "$DIR/http.port") NET_HTTPS=$(cat "$DIR/https.port") NET_WS=$(cat "$DIR/ws.port") NET_WSS=$(cat "$DIR/wss.port") \
	BOINK_CA_FILE="$DIR/ca.pem" BOINK_WS_KEEPALIVE_MS=300 \
	timeout 300 "$CARGO" test --release -j6 -q net_ -- --test-threads=1 > "$DIR/out" 2>&1
rc=$?
grep -E "^test |test result" "$DIR/out" | sed 's/^/[net] /'
if [ $rc -ne 0 ]; then
	echo "[net] FAIL: the wire tests failed ($rc)"
	grep -B2 -A20 "panicked\|^failures:" "$DIR/out" | head -60
	exit 1
fi
echo "[net] all passed"
