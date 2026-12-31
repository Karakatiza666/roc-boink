"""The items overlay-* of tests/android/device.py: controls over a `gpu-surface` on overlay.apk (tests/android/overlay_tpl). The probe
`fingers` gives the window touches of several fingers, which `adb shell input` can not."""
import sys

device = sys.modules["device"]
Fail = device.Fail


class Run:
    def __init__(self, d, player):
        self.d, self.player = d, player

    def item(self, name):
        self.d.launch(cold=True)
        pid = self.d.pid()
        root = self.d.ui()
        self.box = {n.get("text"): self.d.box(n) for n in root.iter("node") if n.get("text")}
        self.window = self.d.box(root.find("node"))
        missing = {"Tap", "Show", "free", "Upper", "Lower", "Jump"} - self.box.keys()
        if missing:
            raise Fail(f"{sorted(missing)}: not on the screen, or under another control")
        note = getattr(self, "t_" + name)()
        self.d.no_crash(pid)
        return note

    def fingers(self, *steps):
        """Each step is `down N X Y`, `move N X Y`, `up N` or `wait MS`."""
        self.d.seq += 1
        self.d.sh(f"am start -n {device.ACT} --es boink.probe fingers --es boink.script '{';'.join((*steps, 'wait 200'))}' --ei boink.seq {self.d.seq}")
        if not self.player.answer(self.d.seq).get("done"):
            raise Fail("the window took no finger")

    def seen(self):
        self.d.tap("Show")
        return next(t for t in (n.get("text") for n in self.d.ui().iter("node")) if t and t.startswith("taps "))

    def want(self, what, taps, fingers):
        got, want = self.seen(), f"taps {taps}; fingers {fingers}"
        if got != want:
            raise Fail(f"{what}: {got!r}, {want!r} is wanted")

    def at(self, text):
        x1, y1, x2, y2 = self.box[text]
        return f"{(x1 + x2) // 2} {(y1 + y2) // 2}"

    # ------------------------------------------------------------ items

    def t_places(self):
        """Each child is at its anchor, inside the padding."""
        w, h = self.window[2], self.window[3]
        b = self.box
        mid = lambda t: ((b[t][0] + b[t][2]) / 2, (b[t][1] + b[t][3]) / 2)
        rules = {
            "Tap at the top": mid("Tap")[1] < h * 0.2 and mid("Tap")[0] < w * 0.3,
            "free in the center": abs(mid("free")[0] - w / 2) < 4 and abs(mid("free")[1] - h / 2) < h * 0.04,
            "Upper at the left": mid("Upper")[0] < w * 0.3 and h * 0.3 < mid("Upper")[1] < h * 0.5,
            "Lower under it": h * 0.5 < mid("Lower")[1] < h * 0.7,
            "Jump in the bottom right corner": mid("Jump")[0] > w * 0.7 and mid("Jump")[1] > h * 0.8,
        }
        bad = [k for k, ok in rules.items() if not ok]
        if bad:
            raise Fail(f"{bad}: the places are {b} in {self.window}")
        return "top, center, left and bottom right"

    def t_touch(self):
        """A finger beside the controls, on a text and in the gap of a container is on the game. One on a control or on a filled panel is not."""
        self.d.tap("Tap")
        w, h = self.window[2], self.window[3]
        # Right of the buttons of the panel.
        self.d.sh(f"input tap {w * 4 // 5} {self.at('Tap').split()[1]}")
        self.want("on the panel", 1, "")
        self.d.sh(f"input tap {w * 3 // 4} {h * 2 // 3}")
        self.want("beside the controls", 1, "down,up")
        self.d.sh(f"input tap {self.at('free')}")
        self.want("on a text", 1, "down,up,down,up")
        gap = (self.box["Upper"][3] + self.box["Lower"][1]) // 2
        self.d.sh(f"input tap {self.at('Upper').split()[0]} {gap}")
        self.want("in the gap of a column", 1, "down,up,down,up,down,up")
        return "3 taps to the game, 2 to the panel"

    def t_two(self):
        """The game gets a finger while another holds a button, in both orders, and the button keeps its own."""
        w, h = self.window[2], self.window[3]
        free, jump = f"{w * 3 // 4} {h * 2 // 3}", self.at("Jump")
        self.fingers(f"down 0 {jump}", "wait 100", f"down 1 {free}", "wait 100", f"move 1 {w // 2} {h * 3 // 5}", "wait 100", "up 1", "wait 100", "up 0")
        self.want("the button first", 0, "jump,down,up,jumped")
        self.fingers(f"down 0 {free}", "wait 100", f"down 1 {jump}", "wait 100", "up 1", "wait 100", "up 0")
        self.want("the game first", 0, "jump,down,up,jumped,down,jump,jumped,up")
        self.fingers(f"down 0 {free}", "wait 100", f"down 1 {self.at('Tap')}", "wait 50", "up 1", "wait 100", "up 0")
        self.want("a click with the second finger", 1, "jump,down,up,jumped,down,jump,jumped,up,down,up")
        return "a held button and a click beside a finger on the game"
