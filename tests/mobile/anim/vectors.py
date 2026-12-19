#!/usr/bin/env python3
"""Writes tests/mobile/anim/vectors.json, the vectors of the mobile animation specs (step anim-test).

    python3 -I tests/mobile/anim/vectors.py [--check]

The values come from this file alone, not from the Zig code: the Bezier is solved by bisection, the
spring by its two complex roots. --check fails when vectors.json is not the output.

A vector: `spec` (the wire text), `side` (in, out), `os` (default android), the flags that must be
read (`state`, `always`, `global`, `stagger`; default false, 0) and `at` ([ms after the begin,
[8 values]]). Or `bad` (why it does not play), or `none` (an `os` spec without this OS).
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


def play(name, frames, side="in", curve="linear", spr=None, duration=400, delay=0, times=None, tail="", wrap=None, kind="keyframes", **more):
    if spr:
        f = spring(*spr)
        total = settle(f)
        text = f"{kind} delay={delay} easing=spring({','.join(map(num, spr))}) frames={body(frames)}{tail}"
        ease = lambda ms: f(ms / 1000)
        times = times or [0, 50, 100, 200, 400, total - 1, total + 1]
    else:
        wire, along = CURVES[curve]
        total = duration
        text = f"{kind} duration={duration} delay={delay} easing={wire} frames={body(frames)}{tail}"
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
    return {"name": name, "spec": text, "side": side, **more, "at": rows}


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
    out.append(play("motion, a curve", [(1, {"dy": 320, "opacity": 0.5})], curve="ease-in-out", duration=300, kind="state", state=True))
    out.append(play("motion, a spring", [(1, {"dy": 320, "sx": 2, "sy": 2})], spr=(1, 300, 20), kind="state", state=True))
    mine = lambda w: lambda t: f"os android={t if w == 'android' else 'tween'} ios={t if w == 'ios' else 'tween'}"
    out.append(play("os, the android part", FLY, wrap=mine("android")))
    out.append(play("os, the ios part", FLY, wrap=mine("ios"), os="ios"))
    out.append(play("os, global outside", FADE, wrap=lambda t: f"os android={t} ios={t} always global", always=True, **{"global": True}))
    out.append(play("os, global inside", FADE, tail=" global", wrap=lambda t: f"os android={t} ios={t}", **{"global": True}))
    out.append(play("always and global", FADE, tail=" always global", always=True, **{"global": True}))
    out.append(play("always only", FADE, tail=" always", always=True))
    stagger = play("stagger", FADE, stagger=40)
    stagger["spec"] = stagger["spec"].replace(" frames", " stagger=40 frames")
    out.append(stagger)
    extra = play("unknown fields", FADE)
    extra["spec"] = extra["spec"].replace(" easing", " later=1 word easing")
    out.append(extra)
    for spec in ("os ios=tween", "os", "os web=x always"):
        out.append({"name": f"nothing: '{spec}'", "spec": spec, "none": True})
    spr = "a spring takes a positive mass and stiffness and a damping of 0 or more"
    ease = "an unknown easing (linear or cubic-bezier(x1,y1,x2,y2))"
    for spec, why in (
        ("", "an empty spec"),
        ("   ", "an empty spec"),
        ("tween duration=200", "an unknown kind (keyframes, state, os)"),
        ("row effect=fade", "an unknown kind (keyframes, state, os)"),
        ("os android=os%20android=keyframes%2520frames=0%252525{}", "an unknown kind (keyframes, state, os)"),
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
        ("state frames=0%25{}", "a state has one frame, 100%"),
        ("state frames=0%25{}100%25{}", "a state has one frame, 100%"),
        ("state frames=100%25{}100%25{}", "a state has one frame, 100%"),
    ):
        out.append({"name": why, "spec": spec, "bad": why})
    return out


def main():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "vectors.json")
    text = "[\n" + ",\n".join(json.dumps(v) for v in vectors()) + "\n]\n"
    if sys.argv[1:] == ["--check"]:
        if open(path, encoding="utf-8").read() != text:
            sys.exit("vectors.json is not the output of tests/mobile/anim/vectors.py: run it")
        return
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


main()
