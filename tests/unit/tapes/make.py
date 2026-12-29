# The shared tapes of contract 2 of core `Tape`, and the listing that each reader must give for them.
#
#   python3 -I tests/unit/tapes/make.py [--check]
#
# This encoder shares no code with the readers and with the recorder (platforms/web/www/tape.js). It
# writes NAME.tape, NAME.txt and tapes.zig here. With --check it writes nothing, and exits 1 when a file differs.
# The readers: tests/unit/tapes/{read.mjs,read.roc}, hostlib/tape/tape.zig (DVUI, macOS, iOS, Android)
# and platforms/blitz/host/src/tape.rs.
#
# A listing has a line for each record before the end, then `whole`, `open`, `cut` or `damaged`:
#
#   head HOST CODE HOLDS FLAGS          texts in hex, `-` for an empty one
#   turn N vsync|arrival WORDS HASH I=WORD.. | EVENTS READBACKS MAIL    the words that are not 0, in hex
#   ask N KIND
#   answer N STATUS own HASH
#   answer N STATUS both|taped NUM TEXT BODY
#   page
#
# A tape with another start has the one line `not a tape` or `contract N`. The reader of core lists
# only the turns and the last line.
import os, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
FRAME_NS = 16666667


def v(n):
    out = b""
    while n > 127:
        out += bytes([n & 127 | 128])
        n >>= 7
    return out + bytes([n])


def u32(n):
    return struct.pack("<I", n)


def some(b):
    return v(len(b)) + b


def hexed(b):
    return b.hex() or "-"


class Tape:
    def __init__(self, host=b"web", code=b"0badcafe", holds=0, flags=b""):
        self.bytes = b"tape" + u32(2) + some(host) + some(code) + v(holds) + some(flags)
        self.lines = [f"head {hexed(host)} {hexed(code)} {holds} {hexed(flags)}"]
        self.block = [0] * 200
        self.vsync = 0
        self.turns = self.asks = 0

    def wide(self, i, n=None):
        if n is None:
            return self.block[i] | self.block[i + 1] << 32
        self.block[i], self.block[i + 1] = n & 0xFFFFFFFF, n >> 32 & 0xFFFFFFFF

    # `words`: those that do not follow from the turn before.
    def turn(self, gap, words={}, arrival=False, wide=True, events=b"", readbacks=b"", mail=b"", hash=7):
        if not arrival and gap:
            self.vsync = gap
        now = self.wide(4) + gap
        self.block[0], self.block[1] = 1, 200 if wide else 37
        if not arrival:
            self.wide(2, self.wide(2) + 1)
        self.wide(4, now)
        self.wide(6, now + (self.vsync or FRAME_NS))
        self.wide(8, gap)
        self.block[13] = self.block[13] + 1 if arrival else 0
        tag = arrival | wide << 1 | bool(words) << 2 | bool(events) << 3 | bool(readbacks) << 4 | bool(mail) << 5
        out = bytes([tag]) + v(gap) + (v(len(words)) if words else b"")
        last = -1
        for i in sorted(words):
            d = (words[i] - self.block[i] + 2**31) % 2**32 - 2**31
            out += v(i - last - 1) + v(2 * d if d >= 0 else -2 * d - 1)
            self.block[i] = words[i]
            last = i
        for l in (events, readbacks, mail):
            out += some(l) if l else b""
        self.bytes += out + u32(hash)
        shown = " ".join(f"{i}={w:x}" for i, w in enumerate(self.block) if w)
        self.lines.append(f"turn {self.turns} {'arrival' if arrival else 'vsync'} {200 if wide else 37} {hash:08x} {shown} | {hexed(events)} {hexed(readbacks)} {hexed(mail)}")
        self.turns += 1
        return self

    def ask(self, kind):
        self.bytes += b"\x80" + v(kind)
        self.lines.append(f"ask {self.asks} {kind}")
        self.asks += 1
        return self

    def answer(self, number, status, form, hash=0, num=0, text=b"", body=b""):
        self.bytes += b"\x81" + v(self.asks - 1 - number) + v(status) + bytes([form])
        line = f"answer {number} {status} "
        if form == 0:
            self.bytes += u32(hash)
            line += f"own {hash:08x}"
        else:
            self.bytes += v(num) + some(text) + some(body)
            line += f"{['', 'both', 'taped'][form]} {num} {hexed(text)} {hexed(body)}"
        self.lines.append(line)
        return self

    def page(self):
        self.bytes += b"\x82"
        self.lines.append("page")
        return self

    def end(self, turns=None):
        self.bytes += b"\x83" + v(self.turns if turns is None else turns)
        return self

    def bad(self, more):
        self.bytes += more
        return self

    # Without the last `n` bytes, which are of the last record.
    def cut(self, n):
        self.bytes = self.bytes[:-n]
        self.lines.pop()
        return self


first = {10: 1280, 11: 720, 12: 0x3F800000}


def load():
    return (
        Tape(holds=5, flags="/é?a=1".encode())
        .ask(120).ask(5).answer(1, 200, 2, num=1798500000123)
        .answer(0, 200, 0, hash=0xFFFFFFFF).turn(0, {**first, 4: 0x80000000, 5: 3}, wide=False)
        .ask(143).ask(149).turn(16600000).answer(3, 200, 1, num=9, text=b"", body=bytes(range(20)))
        .page().answer(2, 2, 0).turn(16700000)
    )


tapes = {
    # Calls that end in another order than they began, a page, turns of 37 and of 200 words.
    "load": (load().turn(33300000, {14: 1, 22: 1, 199: 0xFFFFFFFF}).end(), "whole"),
    # Lists, arrival turns, a time that crosses 32 bits, a word that a host counts in another way.
    "turns": (
        Tape(host=b"", code=b"")
        .turn(0, {**first, 4: 0xFFFFFFF0}).turn(16666667, events=b"\1\0\0\0\x05", mail=b"\1\0\0\0" + bytes(200))
        .turn(400, {30: 0x44A00000}, arrival=True, readbacks=b"\1\0\0\0").turn(1, arrival=True, events=b"\1", readbacks=b"\2", mail=b"\3")
        .turn(5000000000, {2: 9, 6: 0, 7: 0, 13: 4, 30: 0x449FE000}).turn(0).turn(127, {0: 2, 199: 1}, hash=0).turn(128, {0: 1, 199: 0})
        .end(),
        "whole",
    ),
    "empty": (Tape().end(), "whole"),
    # The game stopped while it recorded.
    "open": (load(), "open"),
    "cut-turn": (load().turn(1, {14: 5}).cut(1), "cut"),
    "cut-list": (load().turn(1, mail=bytes(300)).cut(200), "cut"),
    "cut-answer": (load().ask(1).answer(4, 200, 2, text=b"abc").cut(3), "cut"),
    "cut-number": (load().bad(b"\x80\x80"), "cut"),
    "bad-record": (load().bad(b"\x84\x00"), "damaged"),
    "bad-flags": (load().bad(b"\x40\x00"), "damaged"),
    "bad-word": (load().bad(b"\x06\x00\x01\xc8\x01\x02" + u32(7)), "damaged"),
    "bad-value": (load().bad(b"\x06\x00\x01\x00\x80\x80\x80\x80\x10" + u32(7)), "damaged"),
    "bad-number": (load().bad(b"\x80" + b"\xff" * 10 + b"\0"), "damaged"),
    "bad-form": (load().ask(1).bad(b"\x81\x00\x02\x03"), "damaged"),
    "bad-call": (load().bad(b"\x81\x04\x02\x00" + u32(0)), "damaged"),
    "answered-twice": (load().bad(b"\x81\x00\x02\x00" + u32(0)), "damaged"),
    "bad-count": (load().end(4), "damaged"),
    "after-end": (load().end().bad(b"\x82"), "damaged"),
}

files = {}
for name, (tape, last) in tapes.items():
    files[f"{name}.tape"] = tape.bytes
    files[f"{name}.txt"] = "\n".join([*tape.lines, last, ""]).encode()
for name, start, line in [("contract-1", b"tape" + u32(1) + u32(16) + u32(0), "contract 1"), ("not-a-tape", b"RIFF" + u32(2), "not a tape"), ("no-bytes", b"", "not a tape")]:
    files[f"{name}.tape"] = start
    files[f"{name}.txt"] = f"{line}\n".encode()

# For the readers in Zig, which run on devices with no folder of the repo.
rows = "".join(f'    .{{ .name = "{f[:-5]}", .tape = @embedFile("{f}"), .txt = @embedFile("{f[:-5]}.txt") }},\n' for f in sorted(files) if f.endswith(".tape"))
files["tapes.zig"] = f"//! Made by make.py.\npub const all = [_]struct {{ name: []const u8, tape: []const u8, txt: []const u8 }}{{\n{rows}}};\n".encode()

def main():
    if sys.argv[1:] == ["--check"]:
        there = {f: open(os.path.join(HERE, f), "rb").read() for f in os.listdir(HERE) if f.endswith((".tape", ".txt", ".zig"))}
        wrong = sorted(f for f in {*files, *there} if files.get(f) != there.get(f))
        if wrong:
            sys.exit(f"tests/unit/tapes: not as make.py writes them: {', '.join(wrong)}")
        print(f"tapes: {len(tapes) + 3} are as make.py writes them")
    else:
        for f, data in files.items():
            open(os.path.join(HERE, f), "wb").write(data)


if __name__ == "__main__":
    main()
