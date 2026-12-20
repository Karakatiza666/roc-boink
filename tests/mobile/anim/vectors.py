#!/usr/bin/env python3
"""Writes tests/mobile/anim/vectors.json, the vectors of the mobile animation specs (step anim-test).

    python3 -I tests/mobile/anim/vectors.py [--check]

The values come from this file alone, not from the Zig code: the Bezier is solved by bisection, the
spring by its two complex roots. --check fails when vectors.json is not the output.

A vector: `spec` (the wire text), `side` (in, out), `os` (default android), the flags that must be
read (`pose`, `always`, `global`, `stagger`; default false, 0), `floats` (the list that
boink_anim_parse gives, hostlib/anim/boink_anim.h) and `at` ([ms after the begin, [8 values]]).
Or `bad` (why it does not play), or `none` (an `os` spec without this OS).

A track vector (docs/MOBILE_ANIMATION_DESIGN.md 6.1): `track` {`base`, `plays`: [{`begin`, `delay`,
`to`, `duration`, `easing`: ["linear"] or ["bezier", x1, y1, x2, y2] or ["spring", m, k, c]}]}
and `at` ([ms, value]). The value starts at `base`; from the oldest play that has begun to the newest,
`v = v + (to - v) * progress` (the blend rule of SwiftUI); a play never stops another play.
"""
import cmath
import json
import os
import sys

OWN = [1, 0, 0, 0, 0, 1, 1, 0]
FIELD = {"opacity": 0, "dx": 1, "dy": 2, "mx": 3, "my": 4, "sx": 5, "sy": 6, "rotate": 7}


def bezier(x1, y1, x2, y2):
    def f(x):
        if x <= 0 or x >= 1:
            return min(max(x, 0), 1)
        lo, hi = 0.0, 1.0
        for _ in range(200):
            s = (lo + hi) / 2
            if 3 * (1 - s) ** 2 * s * x1 + 3 * (1 - s) * s * s * x2 + s**3 < x:
                lo = s
            else:
                hi = s
        return 3 * (1 - s) ** 2 * s * y1 + 3 * (1 - s) * s * s * y2 + s**3

    return f


def spring(m, k, c):
    d = cmath.sqrt(c * c - 4 * m * k)
    if d == 0:
        d = 1e-5  # critical: two near roots
    a, b = (-c + d) / (2 * m), (-c - d) / (2 * m)
    return lambda t: (1 - (a * cmath.exp(b * t) - b * cmath.exp(a * t)) / (a - b)).real


def settle(f):
    return max([ms for ms in range(1, 10001) if abs(1 - f(ms / 1000)) >= 0.001] or [0]) + 1


def state(fields):
    v = list(OWN)
    for name, x in fields.items():
        v[FIELD[name]] = x
    return v


def at_pos(frames, pos):
    fs = [(t, state(f)) for t, f in frames]
    if fs[0][0] > 0:
        fs.insert(0, (0, OWN))
    if fs[-1][0] < 1:
        fs.append((1, OWN))
    i = 0
    while i + 2 < len(fs) and fs[i + 1][0] <= pos:
        i += 1
    (ta, a), (tb, b) = fs[i], fs[i + 1]
    return [x + (y - x) * (pos - ta) / (tb - ta) for x, y in zip(a, b)]


def num(x):
    return f"{x:.6f}".rstrip("0").rstrip(".")


def encode(s):
    keep = "-_.,()#/:;!{}*+"
    return "".join(ch if ch.isalnum() or ch in keep else f"%{ord(ch):02X}" for ch in s)


def body(frames):
    out = ""
    for t, f in frames:
        v = state(f)
        fns = []
        for name, i, own in (("translate", 1, 0), ("shift", 3, 0), ("scale", 5, 1)):
            if v[i] != own or v[i + 1] != own:
                fns.append(f"{name}({num(v[i])},{num(v[i + 1])})")
        if v[7] != 0:
            fns.append(f"rotate({num(v[7])})")
        decls = [f"opacity:{num(v[0])}"] if v[0] != 1 else []
        if fns:
            decls.append("transform:" + " ".join(fns))
        out += f"{num(t * 100)}%{{{';'.join(decls)}}}"
    return encode(out)


CURVES = {
    "linear": ("linear", lambda x: x),
    "ease-in": ("cubic-bezier(0.42,0,1,1)", bezier(0.42, 0, 1, 1)),
    "ease-out": ("cubic-bezier(0,0,0.58,1)", bezier(0, 0, 0.58, 1)),
    "ease-in-out": ("cubic-bezier(0.42,0,0.58,1)", bezier(0.42, 0, 0.58, 1)),
    "out-cubic": ("cubic-bezier(0.33,1,0.68,1)", bezier(0.33, 1, 0.68, 1)),
    "in-out-cubic": ("cubic-bezier(0.65,0,0.35,1)", bezier(0.65, 0, 0.35, 1)),
    "out-back": ("cubic-bezier(0.34,1.56,0.64,1)", bezier(0.34, 1.56, 0.64, 1)),
}


def floats(frames, total, delay, timing, flags, stagger=0, repeat=1):
    fs = [(t, state(f)) for t, f in frames]
    if fs[0][0] > 0:
        fs.insert(0, (0, OWN))
    if fs[-1][0] < 1:
        fs.append((1, OWN))
    out = [flags, total, delay, stagger, repeat, *timing, len(fs)]
    for t, v in fs:
        out += [t, *v]
    return [x + 0.0 for x in out]


def play(name, frames, side="in", curve="linear", spr=None, duration=400, delay=0, times=None, tail="", wrap=None, kind="keyframes", fields="", repeat=1, alternate=False, **more):
    flags = (1 if more.get("always") else 0) | (2 if more.get("global") else 0) | (8 if kind == "pose" else 0) | (16 if alternate else 0)
    stagger = more.get("stagger", 0)
    if spr:
        f = spring(*spr)
        total = settle(f)
        text = f"{kind} delay={delay} easing=spring({','.join(map(num, spr))}){fields} frames={body(frames)}{tail}"
        timing = [*spr, 0]
        flags |= 4
        ease = lambda ms: f(ms / 1000)
        times = times or [0, 50, 100, 200, 400, total - 1, total + 1]
    else:
        wire, along = CURVES[curve]
        total = duration
        text = f"{kind} duration={duration} delay={delay} easing={wire}{fields} frames={body(frames)}{tail}"
        timing = [float(x) for x in wire[len("cubic-bezier("):-1].split(",")] if curve != "linear" else [0, 0, 1, 1]
        ease = lambda ms: along(ms / duration)
        times = times or [0, duration / 8, duration / 4, duration / 2, duration * 0.9, duration]
    rows = []
    for ms in times:
        t = delay + ms
        e = 1 if ms >= total else ease(ms) if ms > 0 else 0
        v = at_pos(frames, 1 - e if side == "out" else e)
        rows.append([t, [round(x, 6) + 0.0 for x in v]])
    if wrap:
        text = wrap(encode(text))
    return {"name": name, "spec": text, "side": side, **more, "floats": floats(frames, total, delay, timing, flags, stagger, repeat), "at": rows}


FADE = [(0, {"opacity": 0})]
ALL = [(0, {"opacity": 0.25, "dx": 4, "dy": 3, "sx": 0.5, "sy": 2, "rotate": 90})]
FLY = [(0, {"opacity": 0, "dx": -40, "dy": 20})]
F = "frames=0%25{opacity:0}"


def vectors():
    out = []
    for side in ("in", "out"):
        out.append(play(f"fade {side}", FADE, side))
        out.append(play(f"fade {side} with a delay", FADE, side, delay=100, times=[-100, -50, 0, 100, 400]))
        for c in CURVES:
            out.append(play(f"{c} {side}", ALL, side, c, duration=200))
        out.append(play(f"three frames {side}", [(0, {"opacity": 0, "dy": 30}), (0.6, {"dy": -5, "sx": 1.1, "sy": 1.1}), (1, {"opacity": 0.5})], side, "out-cubic"))
        out.append(play(f"own state at both ends {side}", [(0.4, {"rotate": 10}), (0.6, {"rotate": -10})], side))
        out.append(play(f"26 samples {side}", [(k / 25, {"dy": 20 * (1 - k / 25) ** 2}) for k in range(26)], side, times=[0, 7, 100, 333, 399, 400]))
        for what, s in (("underdamped", (1, 100, 10)), ("critical", (1, 100, 20)), ("overdamped", (1, 100, 40)), ("heavy", (2.5, 300, 20))):
            out.append(play(f"{what} spring {side}", FLY, side, spr=s))
    out.append(play("flip", [(0, {"mx": 1, "my": 1})], curve="out-cubic", duration=250))
    out.append(play("motion, a curve", [(1, {"dy": 320, "opacity": 0.5})], curve="ease-in-out", duration=300, kind="pose", pose=True))
    out.append(play("motion, a spring", [(1, {"dy": 320, "sx": 2, "sy": 2})], spr=(1, 300, 20), kind="pose", pose=True))
    mine = lambda w: lambda t: f"os android={t if w == 'android' else 'tween'} ios={t if w == 'ios' else 'tween'}"
    out.append(play("os, the android part", FLY, wrap=mine("android")))
    out.append(play("os, the ios part", FLY, wrap=mine("ios"), os="ios"))
    out.append(play("os, global outside", FADE, wrap=lambda t: f"os android={t} ios={t} always global", always=True, **{"global": True}))
    out.append(play("os, global inside", FADE, tail=" global", wrap=lambda t: f"os android={t} ios={t}", **{"global": True}))
    out.append(play("always and global", FADE, tail=" always global", always=True, **{"global": True}))
    out.append(play("always only", FADE, tail=" always", always=True))
    out.append(play("stagger", FADE, stagger=40, fields=" stagger=40"))
    out.append(play("repeat 3", FADE, fields=" repeat=3", repeat=3))
    out.append(play("repeat forever, alternate", FADE, fields=" repeat=forever alternate=1", repeat=0, alternate=True))
    out.append(play("alternate alone, a spring", FLY, spr=(1, 100, 10), fields=" alternate=1", alternate=True))
    out.append(play("alternate 0", FADE, fields=" alternate=0"))
    out.append(play("the largest repeat", FADE, fields=" repeat=1000000", repeat=1000000))
    out.append(play("repeat on a pose", [(1, {"dy": 8})], kind="pose", pose=True, fields=" repeat=2 alternate=1", repeat=2, alternate=True))
    out.append(play("the largest duration, delay, stagger", FADE, duration=600000, delay=600000, stagger=600000, fields=" stagger=600000", times=[0, 600000, 1200000]))
    out.append(play("a frame at 50 % only", [(0.5, {"opacity": 0.5})]))
    out.append(play("a frame at 0 % only", [(0, {"dx": 5})]))
    out.append(play("a frame at 100 % only", [(1, {"dx": 5})]))
    out.append(play("os, repeat inside", FADE, wrap=lambda t: f"os android={t} ios={t}", fields=" repeat=2", repeat=2))
    extra = play("unknown fields", FADE)
    extra["spec"] = extra["spec"].replace(" easing", " later=1 word easing")
    out.append(extra)
    for spec in ("os ios=tween", "os", "os web=x always"):
        out.append({"name": f"nothing: '{spec}'", "spec": spec, "none": True})
    rep = "a bad repeat (repeat=N or forever, alternate=1)"
    spr = "a spring takes a positive mass and stiffness and a damping of 0 or more"
    ease = "an unknown easing (linear or cubic-bezier(x1,y1,x2,y2))"
    for spec, why in (
        ("", "an empty spec"),
        ("   ", "an empty spec"),
        ("tween duration=200", "an unknown kind (keyframes, pose, os)"),
        ("row effect=fade", "an unknown kind (keyframes, pose, os)"),
        ("os android=os%20android=keyframes%2520frames=0%252525{}", "an unknown kind (keyframes, pose, os)"),
        ("os android=", "an empty spec"),
        (f"keyframes duration=4294967296 {F}", "a bad duration or delay"),
        (f"keyframes delay=-1 {F}", "a bad duration or delay"),
        (f"keyframes stagger=1.5 {F}", "a bad stagger"),
        (f"keyframes easing=spring(1,100) {F}", "a bad spring (spring(mass,stiffness,damping))"),
        (f"keyframes easing=spring(0,100,10) {F}", spr),
        (f"keyframes easing=spring(1e-300,100,10) {F}", spr),
        (f"keyframes easing=bounce {F}", ease),
        (f"keyframes easing=cubic-bezier(1.2,0,0,1) {F}", ease),
        ("keyframes duration=200", "no frames="),
        ("keyframes frames=", "no frames"),
        ("keyframes frames=0", "a frame without %"),
        ("keyframes frames=x%25{}", "a bad frame time"),
        ("keyframes frames=nan%25{}", "a bad frame time"),
        ("keyframes frames=0%25", "a frame without {"),
        ("keyframes frames=0%25{", "a frame without }"),
        ("keyframes frames=0%25{opacity}", "a declaration without :"),
        ("keyframes frames=0%25{opacity:nan}", "a bad number"),
        ("keyframes frames=0%25{opacity:1e999}", "a bad number"),
        ("keyframes frames=0%25{transform:translate(1)}", "a bad translate"),
        ("keyframes frames=0%25{transform:translate(1e10,0)}", "a bad translate"),
        ("keyframes frames=0%25{transform:shift(1,1,1)}", "a bad shift"),
        ("keyframes frames=0%25{transform:scale(inf,1)}", "a bad scale"),
        ("keyframes frames=0%25{transform:rotate()}", "a bad rotate"),
        ("keyframes frames=0%25{transform:skew(1)}", "an unknown transform function (translate, shift, scale, rotate)"),
        ("keyframes frames=0%25{blur:1}", "an unknown property (opacity, transform)"),
        ("keyframes frames=50%25{}0%25{}", "frames out of order"),
        ("keyframes frames=" + "0%25{}" * 65, "more than 64 frames"),
        ("keyframes easing=spring(1,100,10) frames=0%25{}50%25{}", "a spring plays between two states: frames 0% and 100% only"),
        ("pose frames=0%25{}", "a pose has one frame, 100%"),
        (f"keyframes duration=600001 {F}", "a bad duration or delay"),
        (f"keyframes delay=600001 {F}", "a bad duration or delay"),
        (f"keyframes stagger=600001 {F}", "a bad stagger"),
        ("pose duration=600001 frames=100%25{}", "a bad duration or delay"),
        (f"keyframes repeat=0 {F}", rep),
        (f"keyframes repeat=1000001 {F}", rep),
        (f"keyframes repeat=-1 {F}", rep),
        (f"keyframes repeat=1.5 {F}", rep),
        (f"keyframes repeat=Forever {F}", rep),
        (f"keyframes repeat= {F}", rep),
        (f"keyframes alternate=2 {F}", rep),
        (f"keyframes alternate=true {F}", rep),
        (f"keyframes later=%zz {F}", "a % without two hex digits"),
        (f"keyframes later=50% {F}", "a % without two hex digits"),
        (f"keyframes later=%2 {F}", "a % without two hex digits"),
        (f"keyframes later=%FF {F}", "text that is not UTF-8"),
        (f"keyframes later=%C3 {F}", "text that is not UTF-8"),
        ("os android=keyframes%20later=%25zz%20frames=0%2525{} ios=x", "a % without two hex digits"),
        ("pose frames=0%25{}100%25{}", "a pose has one frame, 100%"),
        ("pose frames=100%25{}100%25{}", "a pose has one frame, 100%"),
    ):
        out.append({"name": why, "spec": spec, "bad": why})
    return out + tracks()


def progress(easing):
    if easing[0] == "linear":
        return lambda ms, dur: ms / dur
    if easing[0] == "bezier":
        f = bezier(*easing[1:])
        return lambda ms, dur: f(ms / dur)
    f = spring(*easing[1:])
    return lambda ms, dur: f(ms / 1000)


def track_value(base, plays, ms):
    v = base
    for p in plays:
        if ms < p["begin"]:
            continue
        t = ms - p["begin"] - p["delay"]
        e = 1 if t >= p["duration"] else 0 if t <= 0 else progress(p["easing"])(t, p["duration"])
        v += (p["to"] - v) * e
    return v


def trk(name, base, plays, times):
    full = [{"delay": 0, **p} for p in plays]
    for p in full:
        if p["easing"][0] == "spring":
            p["duration"] = settle(spring(*p["easing"][1:]))
    return {"name": "track: " + name, "track": {"base": base, "plays": full}, "at": [[t, round(track_value(base, full, t), 6) + 0.0] for t in times]}


def tracks():
    lin = ["linear"]
    outc = ["bezier", 0.33, 1, 0.68, 1]
    sp = ["spring", 1, 100, 10]
    return [
        trk("one play", 0, [{"begin": 0, "to": 100, "duration": 300, "easing": outc}], [-10, 0, 40, 150, 299, 300, 500]),
        trk("a delay", 10, [{"begin": 20, "delay": 100, "to": 0, "duration": 200, "easing": lin}], [0, 19, 20, 100, 120, 220, 320, 400]),
        trk("a second play blends", 0, [{"begin": 0, "to": 10, "duration": 200, "easing": lin}, {"begin": 100, "to": 30, "duration": 200, "easing": lin}], [0, 50, 100, 150, 200, 250, 300, 400]),
        trk("a second play, a delay on each", 5, [{"begin": 0, "delay": 30, "to": 15, "duration": 200, "easing": lin}, {"begin": 100, "delay": 60, "to": -10, "duration": 100, "easing": outc}], [0, 30, 100, 160, 230, 260, 400]),
        trk("a spring over a curve", 0, [{"begin": 0, "to": 50, "duration": 400, "easing": outc}, {"begin": 150, "to": 20, "easing": sp}], [0, 100, 150, 200, 300, 400, 600, 1000]),
        trk("two springs, a third play", 1, [{"begin": 0, "to": 0, "easing": ["spring", 1, 300, 20]}, {"begin": 40, "to": 2, "easing": sp}, {"begin": 90, "to": 2.5, "duration": 100, "easing": lin}], [0, 40, 90, 140, 200, 500, 1500]),
        trk("an exit, then the revival", 1, [{"begin": 0, "to": 0, "duration": 300, "easing": lin}, {"begin": 150, "to": 1, "duration": 300, "easing": lin}], [0, 100, 150, 200, 300, 450, 600]),
        trk("an exit with a revival after its end", 1, [{"begin": 0, "to": 0, "duration": 100, "easing": lin}, {"begin": 200, "to": 1, "duration": 100, "easing": lin}], [50, 100, 150, 200, 250, 300]),
        trk("three plays that began at one time", 0, [{"begin": 0, "to": 1, "duration": 100, "easing": lin}] * 3, [0, 50, 100]),
        trk("an old play that is not at its end", 0, [{"begin": 0, "to": 8, "duration": 1000, "easing": lin}, {"begin": 500, "to": 12, "duration": 100, "easing": lin}], [499, 500, 550, 600, 700, 1000]),
        trk("a short play over a long one", 0, [{"begin": 0, "to": 100, "duration": 1000, "easing": lin}, {"begin": 200, "to": 40, "duration": 100, "easing": lin}], [199, 200, 250, 300, 301, 600, 1000, 1200]),
        trk("a short play over two long ones", 3, [{"begin": 0, "to": 100, "duration": 1000, "easing": outc}, {"begin": 100, "to": -50, "duration": 800, "easing": lin}, {"begin": 300, "to": 7, "duration": 60, "easing": lin}], [100, 300, 330, 360, 400, 900, 1000]),
    ]


def main():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "vectors.json")
    text = "[\n" + ",\n".join(json.dumps(v) for v in vectors()) + "\n]\n"
    if sys.argv[1:] == ["--check"]:
        if open(path, encoding="utf-8").read() != text:
            sys.exit("vectors.json is not the output of tests/mobile/anim/vectors.py: run it")
        return
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


if __name__ == "__main__":
    main()
