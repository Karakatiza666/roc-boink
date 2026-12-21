#!/usr/bin/env python3
"""wasm_same.py A.wasm B.wasm: exit 0 when the two modules are the same program up to the
order of their functions, 1 (with the first difference) when not, 2 when one does not parse.

tests/keep/run.sh uses it for "a release build ignores `keep`", where the bytes need not be
equal (below). The check is strict except for the order of functions:

- the type, import, table, memory, global, export, start, element and data sections are
  equal, with each function index replaced by the class of that function (below), and the
  exports and element entries compared in their order;
- the defined functions are the same multiset: each one's class is the hash of its type and
  its body (locals and instructions, every immediate kept), with each called or referenced
  function index replaced by the callee's class, refined until the classes stop splitting;
  a function that only forwards its parameters to another function of its type (`forwards`)
  has that function's class, since a call of either runs the same code.

The one difference that `keep` makes on 67e986d (also on 890d6c8 and f79ae91, and with or
without --specialize=yes, the --opt=speed default) is of that kind: two table slots of the
release wasm of examples/todomvc_l3 swap a function that cannot return and a function that only
forwards to it (the table, the code that stores the slot numbers and the data are otherwise
the same), so every indirect call runs the same code. It does not depend on --specialize, and a
rebuild of the app without `keep` and with one comment line added is byte-identical on all three.

An added function, an added import or export, a changed body or a changed constant differs.
Custom sections (names, producers) are not compared. Only the instructions that Roc's
wasm32 output uses are decoded (MVP, sign extension, saturating conversion, bulk memory,
reference types, tail calls, SIMD); any other opcode exits 2, so nothing passes undecoded.
"""
import hashlib
import sys


class Bad(Exception):
    pass


class R:
    def __init__(self, b, i=0, end=None):
        self.b, self.i, self.end = b, i, len(b) if end is None else end

    def u8(self):
        if self.i >= self.end:
            raise Bad("unexpected end")
        v = self.b[self.i]
        self.i += 1
        return v

    def uleb(self):
        v = s = 0
        while True:
            x = self.u8()
            v |= (x & 0x7F) << s
            s += 7
            if x < 0x80:
                return v

    def sleb(self):
        v = s = 0
        while True:
            x = self.u8()
            v |= (x & 0x7F) << s
            s += 7
            if x < 0x80:
                if x & 0x40:
                    v -= 1 << s
                return v

    def take(self, n):
        if self.i + n > self.end:
            raise Bad("unexpected end")
        v = self.b[self.i:self.i + n]
        self.i += n
        return bytes(v)


def sections(b):
    if b[:8] != b"\0asm\1\0\0\0":
        raise Bad("not a wasm module")
    r = R(b, 8)
    out = []
    while r.i < r.end:
        sid = r.u8()
        n = r.uleb()
        out.append((sid, r.i, r.i + n))
        r.i += n
    return out


VALTYPES = {0x7F, 0x7E, 0x7D, 0x7C, 0x7B, 0x70, 0x6F}


def body_tokens(b, start, end):
    """The instructions of one function body as a list of tokens: bytes and immediates, with
    ('f', i) for a function index and ('t', i) for a type index; and the list of its opcodes."""
    r = R(b, start, end)
    toks = []
    ops = []
    for _ in range(r.uleb()):  # locals
        toks.append(("l", r.uleb(), r.u8()))
    while r.i < r.end:
        op = r.u8()
        toks.append(op)
        ops.append(op)
        if op in (0x02, 0x03, 0x04):  # block type: empty, a value type or a type index
            x = r.b[r.i]
            if x == 0x40 or x in VALTYPES:
                toks.append(r.u8())
            else:
                toks.append(("t", r.sleb()))
        elif op in (0x0C, 0x0D, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26):
            toks.append(r.uleb())
        elif op == 0x0E:
            toks.append(tuple(r.uleb() for _ in range(r.uleb() + 1)))
        elif op in (0x10, 0x12, 0xD2):  # call, return_call, ref.func
            toks.append(("f", r.uleb()))
        elif op in (0x11, 0x13):  # call_indirect, return_call_indirect
            toks.append(("t", r.uleb()))
            toks.append(r.uleb())
        elif op == 0x1C:
            toks.append(tuple(r.u8() for _ in range(r.uleb())))
        elif 0x28 <= op <= 0x3E:
            toks.append((r.uleb(), r.uleb()))
        elif op in (0x3F, 0x40):
            toks.append(r.uleb())
        elif op == 0x41:
            toks.append(r.sleb())
        elif op == 0x42:
            toks.append(r.sleb())
        elif op == 0x43:
            toks.append(r.take(4))
        elif op == 0x44:
            toks.append(r.take(8))
        elif op == 0xD0:
            toks.append(r.u8())
        elif op == 0xFC:
            sub = r.uleb()
            toks.append(sub)
            if sub <= 7:  # saturating conversions
                pass
            elif sub in (9, 11, 13, 15, 16, 17):  # data.drop, memory.fill, elem.drop, table.*
                toks.append(r.uleb())
            elif sub in (8, 10, 12, 14):  # memory.init, memory.copy, table.init, table.copy
                toks.append((r.uleb(), r.uleb()))
            else:
                raise Bad(f"opcode 0xfc {sub} at {r.i}")
        elif op == 0xFD:  # SIMD
            sub = r.uleb()
            toks.append(sub)
            if sub <= 11 or sub in (92, 93):  # loads and v128.store: a memarg
                toks.append((r.uleb(), r.uleb()))
            elif sub in (12, 13):  # v128.const, i8x16.shuffle: 16 bytes
                toks.append(r.take(16))
            elif 21 <= sub <= 34:  # extract_lane, replace_lane
                toks.append(r.u8())
            elif 84 <= sub <= 91:  # load_lane, store_lane: a memarg and a lane
                toks.append((r.uleb(), r.uleb(), r.u8()))
        elif op in (0x00, 0x01, 0x05, 0x0B, 0x0F, 0x1A, 0x1B, 0xD1) or 0x45 <= op <= 0xC4:
            pass
        else:
            raise Bad(f"opcode 0x{op:02x} at {r.i - 1}")
    return toks, ops


def const_expr(r):
    """A constant expression (an offset or a global's value) up to its `end`, as tokens."""
    toks = []
    while True:
        op = r.u8()
        toks.append(op)
        if op == 0x0B:
            return toks
        if op in (0x41, 0x42):
            toks.append(r.sleb())
        elif op == 0x23:
            toks.append(r.uleb())
        elif op == 0xD2:
            toks.append(("f", r.uleb()))
        elif op == 0xD0:
            toks.append(r.u8())
        elif op == 0x43:
            toks.append(r.take(4))
        elif op == 0x44:
            toks.append(r.take(8))
        elif op in (0x6A, 0x6B, 0x6C, 0x7C, 0x7D, 0x7E):  # extended-const
            pass
        else:
            raise Bad(f"constant opcode 0x{op:02x}")


class Mod:
    def __init__(self, path):
        b = open(path, "rb").read()
        self.secs = {}
        for sid, s, e in sections(b):
            if sid == 0:
                continue
            if sid in self.secs:
                raise Bad(f"section {sid} twice")
            self.secs[sid] = (s, e)
        self.b = b
        self.types = []
        if 1 in self.secs:
            r = R(b, *self.secs[1])
            for _ in range(r.uleb()):
                form = r.u8()
                ps = r.take(r.uleb())
                rs = r.take(r.uleb())
                self.types.append((form, ps, rs))
        self.imports = []
        self.nfimports = 0
        if 2 in self.secs:
            r = R(b, *self.secs[2])
            for _ in range(r.uleb()):
                mod = r.take(r.uleb())
                name = r.take(r.uleb())
                kind = r.u8()
                if kind == 0:
                    desc = ("func", self.sig(r.uleb()))
                    self.nfimports += 1
                elif kind == 1:
                    t = r.u8()
                    fl = r.uleb()
                    desc = ("table", t, fl, r.uleb(), r.uleb() if fl & 1 else None)
                elif kind == 2:
                    fl = r.uleb()
                    desc = ("mem", fl, r.uleb(), r.uleb() if fl & 1 else None)
                elif kind == 3:
                    desc = ("global", r.u8(), r.u8())
                else:
                    raise Bad(f"import kind {kind}")
                self.imports.append((mod, name, desc))
        self.ftypes = []
        if 3 in self.secs:
            r = R(b, *self.secs[3])
            self.ftypes = [r.uleb() for _ in range(r.uleb())]
        self.bodies = []
        self.ops = []
        if 10 in self.secs:
            r = R(b, *self.secs[10])
            for _ in range(r.uleb()):
                n = r.uleb()
                toks, ops = body_tokens(b, r.i, r.i + n)
                self.bodies.append(toks)
                self.ops.append(ops)
                r.i += n
        if len(self.bodies) != len(self.ftypes):
            raise Bad("function and code sections differ in length")
        # sections compared as tokens with function indices: table 4, memory 5, global 6,
        # export 7, start 8, element 9, data count 12, data 11
        self.raw = {sid: bytes(b[s:e]) for sid, (s, e) in self.secs.items() if sid in (4, 5, 12)}
        self.globals = []
        if 6 in self.secs:
            r = R(b, *self.secs[6])
            for _ in range(r.uleb()):
                self.globals.append((r.u8(), r.u8(), const_expr(r)))
        self.exports = []
        if 7 in self.secs:
            r = R(b, *self.secs[7])
            for _ in range(r.uleb()):
                name = r.take(r.uleb())
                kind = r.u8()
                idx = r.uleb()
                self.exports.append((name, kind, ("f", idx) if kind == 0 else idx))
        self.start = None
        if 8 in self.secs:
            self.start = ("f", R(b, *self.secs[8]).uleb())
        self.elems = []
        if 9 in self.secs:
            r = R(b, *self.secs[9])
            for _ in range(r.uleb()):
                fl = r.uleb()
                if fl == 0:
                    off = const_expr(r)
                    fs = [("f", r.uleb()) for _ in range(r.uleb())]
                    self.elems.append((fl, off, fs))
                elif fl == 2:
                    tab = r.uleb()
                    off = const_expr(r)
                    kind = r.u8()
                    fs = [("f", r.uleb()) for _ in range(r.uleb())]
                    self.elems.append((fl, tab, off, kind, fs))
                else:
                    raise Bad(f"element segment form {fl}")
        self.data = []
        if 11 in self.secs:
            r = R(b, *self.secs[11])
            for _ in range(r.uleb()):
                fl = r.uleb()
                if fl == 0:
                    off = const_expr(r)
                    self.data.append((fl, off, r.take(r.uleb())))
                elif fl == 1:
                    self.data.append((fl, r.take(r.uleb())))
                elif fl == 2:
                    mem = r.uleb()
                    off = const_expr(r)
                    self.data.append((fl, mem, off, r.take(r.uleb())))
                else:
                    raise Bad(f"data segment form {fl}")
        self.cls = self.classes()

    def sig(self, t):
        if t >= len(self.types):
            raise Bad(f"type index {t}")
        return self.types[t]

    def norm(self, x, cls):
        """x with ('f', i) as the class of function i and ('t', i) as type i's signature."""
        if isinstance(x, tuple) and len(x) == 2 and x[0] == "f":
            return ("F", cls[x[1]])
        if isinstance(x, tuple) and len(x) == 2 and x[0] == "t" and isinstance(x[1], int):
            return ("T", self.sig(x[1]) if x[1] >= 0 else x[1])
        if isinstance(x, (list, tuple)):
            return type(x)(self.norm(y, cls) for y in x)
        return x

    def forwards(self, d):
        """The function that defined function d only calls, or None. A forwarding function has
        no locals of its own, passes its parameters in order to a function of its own type and
        returns its result; or, when that function cannot return (a straight-line body that
        ends in `unreachable`), traps after it. Calling it is calling the other function."""
        t = self.sig(self.ftypes[d])
        body = self.bodies[d]
        n = len(t[1])
        want = [x for k in range(n) for x in (0x20, k)]
        if body[:2 * n] != want or len(body) not in (2 * n + 3, 2 * n + 4):
            return None
        rest = body[2 * n:]
        if rest[0] != 0x10 or rest[-1] != 0x0B:
            return None
        f = rest[1][1]
        if f < self.nfimports or self.sig(self.ftypes[f - self.nfimports]) != t:
            return None
        if len(rest) == 4:
            if rest[2] != 0x00:
                return None
            ops = self.ops[f - self.nfimports]
            straight = not any(x in (0x02, 0x03, 0x04, 0x0C, 0x0D, 0x0E, 0x0F, 0x12, 0x13) for x in ops)
            if not (straight and ops[-2:] == [0x00, 0x0B]):
                return None
        return f

    def classes(self):
        """A class per function index: an import's is its import; a defined function's is
        refined from its type and body until the number of classes stops growing; a
        forwarding function (`forwards`) takes the class of the function it calls."""
        imp = [("import", m, n, d) for m, n, d in self.imports if d[0] == "func"]
        fwd = {self.nfimports + d: f for d in range(len(self.bodies)) if (f := self.forwards(d)) is not None}
        cls = [repr(c) for c in imp] + ["" for _ in self.bodies]
        count = -1
        for _ in range(64):
            new = cls[:self.nfimports]
            for t, body in zip(self.ftypes, self.bodies):
                h = hashlib.sha256(repr((self.sig(t), self.norm(body, cls))).encode()).hexdigest()
                new.append(h)
            for i, f in fwd.items():
                g = f
                for _ in range(len(fwd) + 1):
                    if g not in fwd:
                        break
                    g = fwd[g]
                new[i] = new[g]
            n = len(set(new))
            cls = new
            if n == count:
                return cls
            count = n
        raise Bad("the function classes did not settle")

    def view(self):
        c = self.cls
        return {
            "types": sorted(map(repr, self.types)),
            "imports": [(m, n, d) for m, n, d in self.imports],
            "functions": sorted(c[self.nfimports:]),
            "tables and memory": self.raw,
            "globals": self.norm(self.globals, c),
            "exports": self.norm(self.exports, c),
            "start": self.norm(self.start, c),
            "elements": self.norm(self.elems, c),
            "data": self.norm(self.data, c),
        }


def main():
    if len(sys.argv) != 3:
        print("usage: wasm_same.py A.wasm B.wasm", file=sys.stderr)
        return 2
    try:
        a, b = Mod(sys.argv[1]).view(), Mod(sys.argv[2]).view()
    except (Bad, OSError) as e:
        print(f"wasm_same: {e}", file=sys.stderr)
        return 2
    for k in a:
        if a[k] != b[k]:
            if k == "functions":
                na, nb = len(a[k]), len(b[k])
                print(f"wasm_same: the functions differ ({na} and {nb} defined)")
            else:
                print(f"wasm_same: the {k} differ")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
