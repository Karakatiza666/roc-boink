#!/usr/bin/env python3
"""A frame loop changes the mixer, and the mixed samples change.

    mixer.py APP           runs the window app APP (tests/dvui/apps/mixer.roc) with mixer.txt
    mixer.py --meter LOG   takes the samples of the sound device at its speed, on stdin

The app gets an ALSA default device that pipes its samples (S16, 48 kHz, stereo) into the
meter, and no PulseAudio. BOINK_MEDIA_LIB must name libboink_media.
"""

import array
import os
import pathlib
import shlex
import subprocess
import sys
import tempfile
import time

RATE = 48000
PART = RATE // 10


def meter(log):
    """A line for each tenth of a second: the peak of the left and of the right."""
    due = time.monotonic()
    with open(log, "a") as out:
        while True:
            data = sys.stdin.buffer.read(PART * 4)
            if len(data) < PART * 4:
                return
            s = array.array("h", data)
            out.write(f"{max(map(abs, s[0::2]))} {max(map(abs, s[1::2]))}\n")
            out.flush()
            # The write of the device waits while the pipe is full: this is its clock.
            due += 0.1
            time.sleep(max(0, due - time.monotonic()))


def plateaus(parts):
    """The levels that hold for three parts or more, in order."""
    held, run = [], []
    for p in parts + [(-1000, -1000)]:
        if run and all(abs(a - b) <= 0.06 * max(a, b) + 20 for a, b in zip(p, run[0])):
            run.append(p)
            continue
        if len(run) >= 3:
            held.append(tuple(sorted(x)[len(run) // 2] for x in zip(*run)))
        run = [p]
    return held


def judge(held):
    """Null, else the first change that is not heard."""
    sounding = [i for i, p in enumerate(held) if max(p) > 500]
    if not sounding:
        return "no tone"
    rest = held[sounding[0] :]
    full = rest[0]
    near = lambda a, b: abs(a - b) <= 0.12 * b
    if not near(full[0], full[1]):
        return f"the tone does not start in the middle: {full}"
    quiet = next((i for i, p in enumerate(rest) if near(p[0], full[0] / 4) and near(p[1], full[1] / 4)), None)
    if quiet is None:
        return "no quarter of the gain: the bus did not change"
    right = next((i for i in range(quiet + 1, len(rest)) if rest[i][1] > 2 * rest[i][0] and rest[i][1] > 500), None)
    if right is None:
        return "no sound on the right: the voice did not move"
    if not any(max(p) < 50 for p in rest[right + 1 :]):
        return "no silence: the voice did not stop"
    return None


def main(app):
    here = pathlib.Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory() as tmp:
        log = os.path.join(tmp, "levels")
        pipe = "| " + shlex.join([sys.executable, "-I", str(here / "mixer.py"), "--meter", log])
        conf = os.path.join(tmp, "asound.conf")
        pathlib.Path(conf).write_text(
            "pcm.!default { type plug slave { format S16_LE rate 48000 channels 2 pcm {\n"
            f'    type file file "{pipe}" format raw slave.pcm {{ type null }} }} }} }}\n'
        )
        env = dict(
            os.environ,
            ALSA_CONFIG_PATH=conf,
            PULSE_SERVER="unix:/nonexistent",
            BOINK_ASSETS=str(here.parent / "apps" / "audio" / "assets"),
            SDL_VIDEO_DRIVER="offscreen",
            BOINK_LOG="0",
            BOINK_CHECK="1",
        )
        code = subprocess.run([app, "--input", str(here / "mixer.txt")], env=env, timeout=120).returncode
        try:
            lines = pathlib.Path(log).read_text().split("\n")
        except FileNotFoundError:
            lines = []
        held = plateaus([tuple(map(int, line.split())) for line in lines if line])
    print(f"[mixer] levels (left, right): {held}")
    why = f"the app failed with {code}" if code else judge(held)
    print(f"[mixer] {'FAIL: ' + why if why else 'ok: a bus gain, a place and a stop from a frame loop are heard'}")
    return 1 if why else 0


if __name__ == "__main__":
    if sys.argv[1] == "--meter":
        meter(sys.argv[2])
    else:
        sys.exit(main(os.path.abspath(sys.argv[1])))
