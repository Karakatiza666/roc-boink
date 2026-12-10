#!/usr/bin/env bash
# scripts/release-path-scan.py on a fake release: a bundle (.tar.zst) whose targets/x64glibc/libhost.a
# holds a member with an absolute path. (1) The member's bytes name /home/runner/work/x/.zig-cache/o/:
# the scan fails and names the asset, the path and the member. (2) The member's name is a Zig cache
# path (an ar long name): the scan fails. (3) The same release without the paths: the scan passes.
# Run it in a capped scope (scripts/ci.sh release-tools runs it as one of its jobs); each scan has a
# 60 s limit.
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 1
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"
w=$(mktemp -d "$TMPDIR/path-scan.XXXXXX")
trap 'rm -rf "${w:?}"' EXIT
fails=0
# release DIR MEMBER_NAME MEMBER_TEXT: DIR/roc-boink-fake-0.tar.zst with targets/x64glibc/libhost.a.
release() {
	local d=$1 b=$1.build
	mkdir -p "$d" "$b/targets/x64glibc" "$b/ar"
	printf 'ELF-ish %s end\n' "$3" > "$b/ar/$(basename "$2")"
	python3 -I - "$b/targets/x64glibc/libhost.a" "$2" "$b/ar/$(basename "$2")" <<'PY'
import sys
out, name, body = sys.argv[1], sys.argv[2].encode(), open(sys.argv[3], "rb").read()
def hdr(n, size):
    return b"%-16s%-12s%-6s%-6s%-8s%-10d`\n" % (n, b"0", b"0", b"0", b"644", size)
names = name + b"/\n"
data = b"!<arch>\n" + hdr(b"//", len(names)) + names + (b"\n" if len(names) & 1 else b"")
data += hdr(b"/0", len(body)) + body + (b"\n" if len(body) & 1 else b"")
open(out, "wb").write(data)
PY
	printf 'platform []\n' > "$b/main.roc"
	tar -C "$b" -cf - main.roc targets | zstd -q -o "$d/roc-boink-fake-0.tar.zst"
}
scan() { # NAME WANT_RC DIR PATTERN...
	local name=$1 want=$2 d=$3 rc pat
	shift 3
	timeout 60 python3 -I scripts/release-path-scan.py "$d" "$root" > "$w/$name.log" 2>&1
	rc=$?
	[ "$rc" -eq "$want" ] || { echo "[path-scan-test] FAIL $name: exit $rc, want $want" >&2; cat "$w/$name.log" >&2; fails=$((fails + 1)); return; }
	for pat in "$@"; do
		grep -qF -- "$pat" "$w/$name.log" || { echo "[path-scan-test] FAIL $name: no '$pat' in the output" >&2; cat "$w/$name.log" >&2; fails=$((fails + 1)); return; }
	done
	echo "[path-scan-test] ok: $name"
}
release "$w/body" host_zcu.o "/home/runner/work/x/.zig-cache/o/0123abcd/host_zcu.o"
scan "path in a member" 1 "$w/body" "FAIL roc-boink-fake-0.tar.zst / targets/x64glibc/libhost.a / 1:host_zcu.o: /home/<name>/" ".zig-cache/o/"
release "$w/name" .zig-cache/o/0123abcd/host_zcu.o "clean"
scan "path in a member name" 1 "$w/name" "(member name): .zig-cache/o/"
release "$w/clean" host_zcu.o "/boink/src/host.zig /cargo/registry/src/x.rs"
scan "clean" 0 "$w/clean" "0 findings"
[ $fails -eq 0 ] || { echo "[path-scan-test] $fails failed" >&2; exit 1; }
echo "[path-scan-test] all passed"
