# turns.tape: what the browser records of app.roc in 18 turns.
#
#   python3 -I tests/macos/frame_tape/make.py [--check]
#
# With --check it writes nothing, and exits 1 when the file differs.
import os, struct, sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "../../unit/tapes"))
from make import Tape

MS = 1_000_000
PAGE_PORT = 0x80000003


def words(*w):
    return struct.pack(f"<{len(w)}I", *w)


def padded(text):
    b = text.encode()
    return b + bytes(-len(b) % 4)


# `Frame.Raw.mail` with one text of the page.
def told(text):
    return words(1, 8 + len(padded(text)) // 4, PAGE_PORT, 0, 0, 0, 0, 200, len(text.encode())) + padded(text)


# The hash of the command list of app.roc: one mark.
def hash_of(text):
    h = 0x811C9DC5
    for b in words(1, 0x0401 | (2 + len(padded(text)) // 4) << 16, len(text.encode())) + padded(text):
        h = (h ^ b) * 0x01000193 % 2**32
    return h


# The page shows the loop at turn 1 and then every 100 ms, at the turns 8 and 15. There `follow!` wakes,
# asks the time (kind 5) and sleeps (kind 2).
tape = Tape(flags=b"of the tape")
heard = []
for n in range(1, 19):
    mail = {3: "a", 12: "é b"}.get(n)
    if mail:
        heard.append(mail)
    tape.turn(5000 * MS if n == 1 else 16 * MS, arrival=n == 6, mail=told(mail) if mail else b"", hash=hash_of(f"{n} {'|'.join(heard)}"))
    if n in (8, 15):
        now = tape.asks
        tape.ask(5).answer(now, 200, 2, num=1000 * n).ask(2)
    if n in (11, 17):
        tape.answer(tape.asks - 1, 200, 2)

path = os.path.join(HERE, "turns.tape")
data = tape.end().bytes
if sys.argv[1:] == ["--check"]:
    if open(path, "rb").read() != data:
        sys.exit("tests/macos/frame_tape/turns.tape: not as make.py writes it")
else:
    open(path, "wb").write(data)
