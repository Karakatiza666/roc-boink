#!/bin/sh
# zig build wire: tls-records against real TLS stacks on 127.0.0.1 only.
#   1. echo over TLS 1.3 and TLS 1.2 (Python `ssl`, i.e. OpenSSL), every message checked
#   2. `openssl s_server` TLS 1.3, three suites: the server sends KeyUpdate(update_requested)
#      ("K") and KeyUpdate(update_not_requested) ("k"); the client answers, sends its own
#      KeyUpdate; the server must receive both KeyUpdates (s_server -msg) and decrypt every
#      client line
#   3. `openssl s_server` TLS 1.2: a renegotiation request ("r") is ignored, no bytes leak
# Certificates (a CA, an EC and an RSA leaf for localhost) are made now. Every process has a
# time limit; servers are killed at the end. Needs: sh, python3, openssl.
# usage: wire.sh <wire binary> <echo_server.py> [echo messages]
set -u
BIN=$1
ECHO=$2
N=${3:-2000}
DIR=$(mktemp -d "${TMPDIR:-/tmp}/tls-records-wire.XXXXXX") || exit 1
PIDS=""
cleanup() {
	for p in $PIDS; do kill "$p" 2>/dev/null; done
	wait 2>/dev/null
	rm -rf "$DIR"
}
trap cleanup EXIT INT TERM
fail() { echo "[wire] FAIL: $*"; exit 1; }
command -v openssl >/dev/null 2>&1 || fail "openssl not found"
command -v python3 >/dev/null 2>&1 || fail "python3 not found"

# ---- certificates
cat > "$DIR/ext.cnf" <<CNF
subjectAltName=DNS:localhost,IP:127.0.0.1
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
CNF
(
	cd "$DIR" &&
		timeout 30 openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 \
			-subj "/CN=tls-records test CA" -keyout ca.key -out ca.pem &&
		timeout 30 openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj /CN=localhost \
			-keyout ec.key -out ec.csr &&
		timeout 30 openssl x509 -req -in ec.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 2 \
			-extfile ext.cnf -out ec.pem &&
		timeout 60 openssl req -newkey rsa:2048 -nodes -subj /CN=localhost -keyout rsa.key -out rsa.csr &&
		timeout 30 openssl x509 -req -in rsa.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 2 \
			-extfile ext.cnf -out rsa.pem
) >"$DIR/certs.log" 2>&1 || { cat "$DIR/certs.log"; fail "making certificates"; }
CA=$DIR/ca.pem

free_port() { python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }

# ---- 1. echo
echo_run() { # name version cert key [ciphers]
	timeout 120 python3 -I "$ECHO" "$2" "$DIR/$3.pem" "$DIR/$4.key" "$DIR/$1.port" ${5:-} >"$DIR/$1.log" 2>&1 &
	PIDS="$PIDS $!"
	i=0
	while [ ! -f "$DIR/$1.port" ]; do
		i=$((i + 1))
		[ $i -gt 100 ] && fail "echo server $1 did not start"
		sleep 0.1
	done
	echo "[wire] $1"
	timeout 120 "$BIN" echo "$(cat "$DIR/$1.port")" "$N" "$CA" || { cat "$DIR/$1.log"; fail "$1"; }
}
echo_run echo-tls13 1.3 ec ec
echo_run echo-tls12-aes 1.2 rsa rsa ECDHE-RSA-AES256-GCM-SHA384
echo_run echo-tls12-chacha 1.2 rsa rsa ECDHE-RSA-CHACHA20-POLY1305

# ---- 2. and 3. openssl s_server, scripted from stdin
s_server_run() { # name cmd1 cmd2 client-KeyUpdates s_server-args...
	name=$1 c1=$2 c2=$3 kus=$4
	shift 4
	port=$(free_port)
	log=$DIR/$name.log
	(
		sleep 1.5
		printf 'from-server-1\n'; sleep 0.4; printf '%s\n' "$c1"; sleep 0.3; printf 'from-server-2\n'; sleep 0.6
		printf 'from-server-3\n'; sleep 0.3; printf '%s\n' "$c2"; sleep 0.3; printf 'from-server-4\n'; sleep 0.6
		printf 'from-server-5\n'; sleep 0.6; printf 'from-server-6\n'; sleep 1; printf 'Q\n'
	) | timeout 20 openssl s_server -accept "$port" -naccept 1 -msg "$@" >"$log" 2>&1 &
	PIDS="$PIDS $!"
	i=0
	until grep -q ACCEPT "$log" 2>/dev/null; do
		i=$((i + 1))
		[ $i -gt 100 ] && { cat "$log"; fail "s_server $name did not start"; }
		sleep 0.05
	done
	echo "[wire] $name"
	timeout 20 "$BIN" script "$port" "$CA" || { cat "$log"; fail "$name: client"; }
	i=0
	until grep -q 'hello-4 (last)' "$log"; do
		i=$((i + 1))
		[ $i -gt 40 ] && { cat "$log"; fail "$name: the server did not decrypt every client line"; }
		sleep 0.05
	done
	grep -qiE 'bad record mac|decryption failed|fatal' "$log" && { cat "$log"; fail "$name: server-side TLS error"; }
	# -msg logs every handshake message the server receives: our answer to "K" and our own update.
	got=$(grep -cE '^<<< .*KeyUpdate' "$log")
	[ "$got" -eq "$kus" ] || { cat "$log"; fail "$name: the server received $got KeyUpdates from us, want $kus"; }
	# ... and every one it sent (2 KeyUpdates, or a HelloRequest per "r").
	sent=$(grep -cE '^>>> .*(KeyUpdate|HelloRequest)' "$log")
	[ "$sent" -ge 2 ] || { cat "$log"; fail "$name: the server sent $sent KeyUpdates/HelloRequests, want 2"; }
	for l in hello-1 hello-2 hello-3; do grep -q "$l" "$log" || fail "$name: server missed $l"; done
	echo "[wire] $name: the server decrypted all 4 client lines and $kus KeyUpdates from us"
}
for cs in TLS_AES_128_GCM_SHA256 TLS_AES_256_GCM_SHA384 TLS_CHACHA20_POLY1305_SHA256; do
	s_server_run "keyupdate-$cs" K k 2 -tls1_3 -ciphersuites "$cs" -cert "$DIR/ec.pem" -key "$DIR/ec.key"
done
s_server_run renegotiate-tls12 r r 0 -tls1_2 -cert "$DIR/rsa.pem" -key "$DIR/rsa.key"
echo "[wire] all passed"
