#!/usr/bin/env bash
# scripts/release-path-scan.py on a fake release: a bundle (.tar.zst) whose targets/x64glibc/libhost.a
# holds a member with an absolute path. (1) The member's bytes name /home/runner/work/x/.zig-cache/o/:
# the scan fails and names the asset, the path and the member. (2) The member's name is a Zig cache
# path (an ar long name): the scan fails. (3) The same release without the paths: the scan passes.
# Run it in a capped scope (scripts/ci.sh release-tools runs it as one of its jobs); each scan has a
# 300 s limit.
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
	timeout 300 python3 -I scripts/release-path-scan.py "$d" "$root" > "$w/$name.log" 2>&1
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
# The libaccesskit.a allowlist. (a) A synthetic libaccesskit.a with the allowed text, not AccessKit's:
# fails. (b) The allowed text in another file of the bundle (libhost.a): fails on that file. With
# the zig-pkg copies (pinned in the scan): for each target, AccessKit's copy after
# release-normalize.py passes and one byte changed fails; another target's copy fails, and so does a
# root without the copy. Without them those cases are skipped, saying so.
allowed=/home/runner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/serde-1.0.0/src/lib.rs
fakebundle() { # DIR FILE TEXT: DIR/roc-boink-dvui-platform-0.tar.zst with targets/x64glibc/FILE
	local b=$1.build
	mkdir -p "$1" "$b/targets/x64glibc"
	printf 'not an archive %s end\n' "$3" > "$b/targets/x64glibc/$2"
	tar -C "$b" -cf - targets | zstd -q -o "$1/roc-boink-dvui-platform-0.tar.zst"
}
fakebundle "$w/synth" libaccesskit.a "$allowed"
scan "accesskit: synthetic file with the allowed text" 1 "$w/synth" "targets/x64glibc/libaccesskit.a / -: allowlisted file not proven"
fakebundle "$w/other" libhost.a "$allowed"
scan "accesskit: allowed text in another file" 1 "$w/other" "targets/x64glibc/libhost.a / -: /home/<name>/" "targets/x64glibc/libhost.a / -: absolute .cargo/registry/src/"
# The pinned library of each target: "TARGET zig-pkg/..." lines.
libs=$(python3 -I -c 'import importlib.util as u, sys; s = u.spec_from_file_location("s", sys.argv[1]); m = u.module_from_spec(s); s.loader.exec_module(m); [print(t, "zig-pkg/%s/%s" % (m.ACCESSKIT[1], r)) for t, (r, _) in m.ACCESSKIT[2].items()]' scripts/release-path-scan.py)
akrel() { # DIR TARGET LIB [FLIP]: DIR/roc-boink-dvui-platform-0.tar.zst with targets/TARGET/libaccesskit.a from LIB
	local b=$1.build t=$2
	mkdir -p "$1" "$b/targets/$t"
	cp "$3" "$b/targets/$t/libaccesskit.a"
	chmod u+w "$b/targets/$t/libaccesskit.a"
	python3 -I scripts/release-normalize.py "$b/targets/$t/libaccesskit.a" 2> /dev/null
	[ -z "${4:-}" ] || python3 -I -c 'import sys; p = sys.argv[1]; d = bytearray(open(p, "rb").read()); d[len(d) // 2] ^= 1; open(p, "wb").write(d)' "$b/targets/$t/libaccesskit.a"
	tar -C "$b" -cf - targets | zstd -q -o "$1/roc-boink-dvui-platform-0.tar.zst"
}
glibc=$(printf '%s\n' "$libs" | sed -n 's/^x64glibc //p')
if [ -f "$glibc" ]; then
	while read -r t ak; do
		akrel "$w/ak-$t" "$t" "$ak"
		scan "accesskit $t: upstream copy" 0 "$w/ak-$t" "0 findings"
		akrel "$w/akflip-$t" "$t" "$ak" flip
		scan "accesskit $t: one byte changed" 1 "$w/akflip-$t" "allowlisted file not proven: not accesskit-c 0.23.0 of $t"
	done <<< "$libs"
	akrel "$w/akcross" x64mingw "$glibc"
	scan "accesskit: the library of another target" 1 "$w/akcross" "allowlisted file not proven: not accesskit-c 0.23.0 of x64mingw"
	mkdir -p "$w/noroot"
	timeout 300 python3 -I scripts/release-path-scan.py "$w/ak-x64glibc" "$w/noroot" > "$w/noak.log" 2>&1
	rc=$?
	if [ $rc -eq 1 ] && grep -qF "no upstream copy" "$w/noak.log"; then
		echo "[path-scan-test] ok: accesskit: no upstream copy"
	else
		echo "[path-scan-test] FAIL accesskit: no upstream copy: exit $rc" >&2
		cat "$w/noak.log" >&2
		fails=$((fails + 1))
	fi
else
	echo "[path-scan-test] skip: accesskit: upstream copies, one byte changed, another target, no upstream copy (no zig-pkg accesskit-c; build the DVUI host)"
fi
[ $fails -eq 0 ] || { echo "[path-scan-test] $fails failed" >&2; exit 1; }
echo "[path-scan-test] all passed"
