#!/usr/bin/env python3
"""The synthetic recordings of the iOS replay app (docs/MOBILE_ANIMATION_DESIGN.md 10.1): the seven cases, and the probes of the risks.

    python3 -I tests/ios/cases.py OUT

Writes OUT/<case>/{turns.bin,intents.txt,gaps}, the files of tests/mobile/parity (boink_mobile.h, "Conformance corpus") and the
gaps of the replay app. The spec texts are those that packages/mobile/MobileAnim.roc gives. `zig build ios-core-test` plays each
case on a fake clock, scripts/ios.sh plays it in the simulator, and tests/ios/check.py reads the result."""
import os
import struct
import sys

NONE = 0xFFFFFFFF
NO_BLOCK = 0xFFFFFFFF
TEMPLATE, PROTO, ATTRDEF, HANDLER, SLOT, CLONE, TEXT, ATTR = 1, 2, 3, 4, 5, 6, 7, 8
MOVE, REMOVE, INTRO, LEAVE, REVIVE, FLIP = 14, 15, 16, 17, 18, 19
ELEMENT, TEXT_NODE, HOLE_TEXT, ANCHOR = 0, 1, 2, 3
STATIC, HOLE = 10, 11

OUT_CUBIC = "cubic-bezier(0.33,1,0.68,1)"


def keyframes(frames, duration=400, delay=0, easing="linear", stagger=0, spring=None, repeat=1, alternate=False):
    """The wire of MobileAnim: `frames` is the encoded text of the frames. `repeat` (a count or "forever") and `alternate` are for `play:`."""
    time = f"delay={delay} easing=spring({spring})" if spring else f"duration={duration} delay={delay} easing={easing}"
    passes = (f" repeat={repeat}" if repeat != 1 else "") + (" alternate=1" if alternate else "")
    return f"keyframes {time}{f' stagger={stagger}' if stagger else ''}{passes} frames={frames}"


def fly(y, opacity=0, **k):
    head = "" if opacity == 1 else f"opacity:{opacity};"
    return keyframes("0%25{" + head + f"transform:translate(0,{y})" + "}", **{"easing": OUT_CUBIC, **k})


def fade(**k):
    return keyframes("0%25{opacity:0}", **k)


def pose(body, duration=300, delay=0, easing=OUT_CUBIC, spring=None):
    time = f"delay={delay} easing=spring({spring})" if spring else f"duration={duration} delay={delay} easing={easing}"
    return f"pose {time} frames=100%25{{{body}}}"


class Case:
    """The host side of a recording: the records of each turn, the intents and the gaps."""

    def __init__(self, gaps=()):
        self.turns, self.intents, self.gaps = [], [], list(gaps)
        self.next_node, self.next_tmpl, self.next_block = 1, 0, 0
        self.recs, self.arena = [], bytearray()
        # The mount: a column with padding and an anchor at its end.
        col = self.template([(ELEMENT, NONE, "column", {"padding": "40 160 16 16", "spacing": "8"}, None), (ANCHOR, 0, "", {}, None)])
        self.column, self.block0 = self.clone(col, NONE)
        self.anchor = self.column + 1
        self.turn('start ""')

    def rec(self, code, a=0, b=0, c=0, d=0, s1="", s2="", block=0):
        w = []
        for s in (s1, s2):
            e = s.encode()
            w += [len(self.arena) if e else 0, len(e)]
            self.arena += e
        self.recs.append(struct.pack("<10IQ", code, a, b, c, d, *w, 0, block))

    def turn(self, intent, gap=None):
        """Ends the batch of `intent`."""
        t = len(self.turns)
        self.turns.append((self.recs, bytes(self.arena)))
        self.intents.append(f"{t} {intent}")
        if gap is not None:
            self.gaps.append(f"{t} {gap}")
        self.recs, self.arena = [], bytearray()

    def template(self, protos):
        """protos: (kind, parent, name or text, static attributes, the name of a hole attribute or None)."""
        t = self.next_tmpl
        self.next_tmpl += 1
        slots = [i for i, p in enumerate(protos) if p[0] == ANCHOR]
        self.rec(TEMPLATE, t, len(protos), 0, len(slots))
        for kind, parent, name, attrs, hole in protos:
            self.rec(PROTO, kind, parent, len(attrs) + (1 if hole else 0), 0, name)
            for i, (k, v) in enumerate(attrs.items()):
                self.rec(ATTRDEF, STATIC, i, 0, 0, k, v)
            if hole:
                self.rec(ATTRDEF, HOLE, len(attrs), 0, 0, hole)
        for s in slots:
            self.rec(SLOT, s, 0)
        return t, len(protos)

    def clone(self, tmpl, before):
        base, block = self.next_node, self.next_block
        self.next_node += tmpl[1]
        self.next_block += 1
        self.rec(CLONE, tmpl[0], base, before, 0, block=block)
        return base, block

    def text(self, attrs, color="#ff0000", label="Ink", hole=None):
        """A template of one text. Red, green and blue texts are seen by the pixel probe."""
        return self.template([(ELEMENT, NONE, "text", {"text-style": "display-large", "color": color, **attrs}, hole), (TEXT_NODE, 0, label, {}, None)])

    def show(self, tmpl, before=None):
        base, block = self.clone(tmpl, self.anchor if before is None else before)
        self.rec(INTRO, base, base, 0, base)
        return base, block

    def leave(self, n, last=None):
        self.rec(LEAVE, 0, n[0], last or n[0], 0, block=n[1])

    def revive(self, n, last=None):
        self.rec(REVIVE, n[0], last or n[0], block=n[1])

    def gone(self, n, last=None):
        """The turn of `left`: the engine removes the block."""
        self.rec(REMOVE, n[0], last or n[0])
        self.turn(f"left {n[1]} -> 1")

    def late(self, n, gap=None):
        self.turn(f"left {n[1]} -> 0", gap)

    def pose(self, n, index, text):
        self.rec(ATTR, n[0], index, 0, 0, "pose", text)

    def go(self, gap=None):
        self.turn('dispatch 0 0 "" -> 1', gap)

    def write(self, folder):
        os.makedirs(folder, exist_ok=True)
        data = bytearray(b"BMOB" + struct.pack("<II", 1, len(self.turns)))
        for recs, arena in self.turns:
            data += struct.pack("<II", len(recs), len(arena)) + b"".join(recs) + arena
        for name, body in (("turns.bin", bytes(data)), ("intents.txt", "\n".join(self.intents).encode() + b"\n"), ("gaps", "\n".join(self.gaps).encode() + b"\n")):
            with open(os.path.join(folder, name), "wb") as f:
                f.write(body)


def in_out(spec, **k):
    """A text comes in, stays, and goes."""
    c = Case(**k)
    n = c.show(c.text({"data-boink-t": spec}))
    c.go()
    return c, n


def enter():
    """1: an enter with OutCubic, and its exit at rest."""
    c, n = in_out(fly(40, duration=600))
    c.leave(n)
    c.go(1000)
    c.gone(n)
    return c


def frames():
    """2: three frames, linear. The first and the last state are not the own state in every field."""
    spec = keyframes("0%25{opacity:0;transform:rotate(90)}50%25{transform:translate(30,0)%20scale(1.5,1.5)}100%25{opacity:0.8}", duration=900)
    c, n = in_out(spec)
    c.leave(n)
    c.go(1300)
    c.gone(n)
    return c


def own_rest():
    """An open layer at rest is the own state, also when its frame at 100 % is another one: 2 and 3 frames, in, rest, out, back, rest."""
    c = Case(gaps=["pixels"])
    two = "0%25{opacity:0}100%25{opacity:0.5;transform:translate(60,0)}"
    three = "0%25{opacity:0}50%25{opacity:0.2}100%25{opacity:0.5;transform:translate(60,0)}"
    ns = [c.show(c.text({"data-boink-in": keyframes(f, duration=1000), "data-boink-out": keyframes(f, duration=1000)}, color=x)) for f, x in ((two, "#ff0000"), (three, "#0000ff"))]
    c.go()
    for n in ns:
        c.leave(n)
    c.go(1800)
    for n in ns:
        c.revive(n)
    c.go(500)
    c.late((0, 0), 2000)
    return c


def spring():
    """3: the default spring, in and out: it passes its target, and `left` comes when it rests."""
    c, n = in_out(fly(40, opacity=1, spring="1,100,10"))
    c.leave(n)
    c.go(2000)
    c.gone(n)
    return c


def exit_mid():
    """4: an exit in the middle of the enter: the enter goes on, the exit has its own layer."""
    c = Case()
    n = c.show(c.text({"data-boink-in": fly(60, duration=800), "data-boink-out": keyframes("0%25{opacity:0;transform:scale(0.5,0.5)}", duration=600, easing=OUT_CUBIC)}))
    c.go()
    c.leave(n)
    c.go(400)
    c.gone(n)
    return c


def revive_mid():
    """5: a revival in the middle of an exit: it comes back from the drawn value, and gives no `left`."""
    c = Case()
    n = c.show(c.text({"data-boink-out": fly(60, duration=800)}))
    c.go()
    c.leave(n)
    c.go(600)
    c.revive(n)
    c.go(400)
    c.late(n, 2000)
    return c


def revive_spring():
    """5 with a spring: the velocity is kept, as the sum of two plays."""
    c = Case()
    n = c.show(c.text({"data-boink-out": fly(60, opacity=1, spring="1,100,10")}))
    c.go()
    c.leave(n)
    c.go(600)
    c.revive(n)
    c.go(150)
    c.late(n, 2500)
    c.leave(n)
    c.go(100)
    c.gone(n)
    return c


def toggle():
    """An exit and its revival again and again, faster than they play: one `left` at the end, and no guard line."""
    c = Case()
    n = c.show(c.text({"data-boink-out": fly(60, duration=500)}))
    c.go()
    for i in range(5):
        c.leave(n)
        c.go(200 if i else 600)
        c.revive(n)
        c.go(200)
    c.leave(n)
    c.go(200)
    c.gone(n)
    return c


def posed(a, b, gap):
    c = Case()
    n = c.show(c.text({}, hole="pose"))
    c.pose(n, 2, pose("transform:translate(0,200)"))
    c.go()
    c.pose(n, 2, a)
    c.go()
    c.pose(n, 2, b)
    c.go(gap)
    c.late((0, 0), 2000)
    return c


def pose_mid():
    """6: a second pose in the middle of the first."""
    return posed(pose("", duration=800), pose("opacity:0.3;transform:translate(60,100)%20scale(0.5,1.5)%20rotate(45)", duration=600), 400)


def pose_spring():
    """6 with springs of two kinds."""
    return posed(pose("", spring="1,100,10"), pose("transform:translate(60,100)", spring="2,300,25.5"), 200)


def still():
    """The pixel probe against known opacities that rest: it gives the calibration of the other pixel cases."""
    c = Case(gaps=["pixels"])
    n = c.show(c.text({}, hole="pose"))
    c.pose(n, 2, pose("opacity:0.1", duration=100))
    c.go()
    for o in (0.3, 0.5, 0.7, 0.8, 0.9, 0.95):
        c.pose(n, 2, pose(f"opacity:{o}", duration=100))
        c.go()
    c.late((0, 0), 800)
    return c


def reduced():
    """7: with reduced motion nothing plays and `left` comes at once; a spec with `always` plays as case 1."""
    c = Case()
    plain = c.text({"data-boink-t": fly(40, duration=600)})
    n = c.show(plain)
    c.go()
    c.leave(n)
    c.go()
    c.gone(n)
    always = c.show(c.text({"data-boink-t": fly(40, duration=600) + " always"}, color="#0000ff"))
    n = c.show(plain)
    c.go()
    c.leave(always)
    c.go(1000)
    c.gone(always)
    return c


def stagger():
    """Three texts of one block: each starts 120 ms after the one before, in and out."""
    c = Case()
    spec = fly(40, duration=400, stagger=120)
    protos = []
    for i, color in enumerate(("#ff0000", "#00ff00", "#0000ff")):
        protos += [(ELEMENT, NONE, "text", {"text-style": "display-large", "color": color, "data-boink-t": spec}, None), (TEXT_NODE, 2 * i, "Ink", {}, None)]
    base, block = c.clone(c.template(protos), c.anchor)
    c.rec(INTRO, base, base + 4, 0, base)
    c.go()
    c.leave((base, block), base + 4)
    c.go(1000)
    c.gone((base, block), base + 4)
    return c


def one_turn(gaps=()):
    """Risk R3: three plays of one batch with three timings: an enter, a pose and an exit of the same node, and a new text above
    that moves the node in the layout (the layout must not play)."""
    c = Case(gaps)
    n = c.show(c.text({"data-boink-out": keyframes("0%25{opacity:0}", duration=900)}, hole="pose"))
    c.pose(n, 3, pose(""))
    m = c.show(c.text({"data-boink-in": fade(duration=200)}, color="#00ff00"))
    c.go()
    c.leave(n)
    c.pose(n, 3, pose("transform:translate(120,0)", duration=1500, easing="linear"))
    c.show(c.text({"data-boink-in": fly(0, duration=400)}, color="#0000ff"), before=n[0])
    c.go(800)
    c.gone(n)
    assert m
    return c


def one_turn_drawn():
    """The same with the pixel probe. It costs 25 to 100 ms of the main thread for each capture, so the times are not judged."""
    return one_turn(["pixels"])


def move():
    """A move (FLIP): the last of three items goes to the top in 1 s. The pixels show that the items move."""
    c = Case(gaps=["pixels"])
    flip = keyframes("0%25{transform:shift(1,1)}", duration=1000)
    items = [c.show(c.text({"data-boink-animate": flip}, color=x)) for x in ("#ff0000", "#00ff00", "#0000ff")]
    c.go()
    c.rec(MOVE, items[2][0], items[2][0], items[0][0])
    c.rec(FLIP, c.anchor)
    c.go()
    c.late((0, 0), 1500)
    return c


def remount():
    """Risk R4: the view of the node goes and comes again: the enter does not start a second time."""
    c, n = in_out(fly(40, duration=300))
    c.gaps.append("2 remount")
    c.leave(n)
    c.go()
    c.gone(n)
    return c


# The value of the bar, and the part that UIKit must have. `nan` and a value over the max are wrong input.
BAR = [("3", 0.3), ("7", 0.7), ("nan", 0.0), ("12", 1.0), ("-1", 0.0)]


def progress():
    """The element `progress`: a spinner that fades in and out, then a bar whose value changes. tests/ios/check.py reads the UIKit views."""
    c = Case(gaps=["natives"])
    n = c.show(c.template([(ELEMENT, NONE, "progress", {"indeterminate": "", "aria-label": "Loading", "data-boink-t": fade(duration=300)}, None)]))
    c.go()
    c.leave(n)
    c.go(1000)
    c.gone(n)
    n = c.clone(c.template([(ELEMENT, NONE, "progress", {"max": "10", "aria-label": "Upload"}, "value")]), c.anchor)
    for v, _ in BAR:
        c.rec(ATTR, n[0], 2, 0, 0, "value", v)
        c.go()
    c.rec(REMOVE, n[0], n[0])
    c.go()
    return c


def slow():
    """The fade of 2 s for the screenshot of the simulator, four times, because a screenshot can take longer than a fade."""
    c = Case(gaps=["pixels"])
    text = c.text({"data-boink-in": fade(duration=2000)})
    n = None
    for _ in range(4):
        if n:
            c.leave(n)
            c.go(2800)
            c.gone(n)
        n = c.show(text)
        c.go()
    c.late((0, 0), 2800)
    return c


# The two plays of the case `loop`: delay and length (all passes) in ms.
LOOP_A, LOOP_B = (100, 1200), (0, None)


def loop():
    """`play:` (docs/KEYFRAMES_DESIGN.md 2): two passes, the second back, that end by themselves; and a forever play that runs until its
    node goes. No exit waits for it."""
    c = Case()
    c.show(c.text({"data-boink-play": keyframes("0%25{opacity:0.2}", duration=600, delay=LOOP_A[0], repeat=2, alternate=True)}))
    b = c.show(c.text({"data-boink-play": keyframes("0%25{opacity:0.2;transform:rotate(90)}", duration=500, repeat="forever")}, color="#0000ff"))
    c.go()
    c.leave(b)
    c.go(2500)
    c.gone(b)
    return c


CASES = [enter, frames, own_rest, spring, exit_mid, revive_mid, revive_spring, toggle, pose_mid, pose_spring, still, reduced, stagger, one_turn, one_turn_drawn, move, remount, progress, slow, loop]

if __name__ == "__main__":
    for f in CASES:
        f().write(os.path.join(sys.argv[1], f.__name__))
