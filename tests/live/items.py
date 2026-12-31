#!/usr/bin/env python3
# `boink emit --live` with the store of items (zig/boink/src/items.zig) against the whole file.
#   python3 -I tests/live/items.py BOINK ROC [EDITS] [SEED]
#
# After each edit the same command runs twice: with the store, and with a script as the compiler. boink has no store for
# a script, because it cannot know which compiler that starts. So the second run gives the rows of the whole file.
# Both must have the same rows, with the same exit code.
#
# | Case | Check |
# | --- | --- |
# | Site, Arena, Walls | the rows are the same, and a second run compiles nothing |
# | one edit each | the rows are the same, and only the items that EDITS names are compiled |
# | random edits | items that are new, gone, moved, renamed or changed, and helpers: the rows are the same |
# | the store cut, changed, empty, of another file | the rows are the same |
# | the time and the length of a file stay | an edit is seen |
# | a package changes, another compiler | all items are compiled again |
# | an edit with a fault | the same text and exit code as with the whole file, and the next good edit has the right rows |
#
# The rows of the store go through the join of this file, not through that of the engine, which has its own tests (`Level.of_parts`).
import os, random, re, shutil, struct, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
BOINK = os.path.dirname(os.path.dirname(HERE))
WORK = os.path.join(BOINK, ".tmp/live/items")
LIVE = os.path.join(WORK, ".boink/app.live")
OWN_LINE = 0x80000000


def read(path):
    with open(path, "rb") as f:
        return f.read()


def write(path, data):
    with open(path, "wb") as f:
        f.write(data if isinstance(data, bytes) else data.encode())


def value(data, at):
    # The MessagePack value at `at`, and where it ends. Floats stay bytes, so that each bit counts.
    b = data[at]
    at += 1
    if b < 0x80:
        return b, at
    if b >= 0xE0:
        return b - 0x100, at
    if b in (0xC0, 0xC2, 0xC3):
        return {0xC0: None, 0xC2: False, 0xC3: True}[b], at
    fixed = {0xCC: "B", 0xCD: "H", 0xCE: "I", 0xCF: "Q", 0xD0: "b", 0xD1: "h", 0xD2: "i", 0xD3: "q"}
    if b in fixed:
        n = struct.calcsize(fixed[b])
        return struct.unpack(">" + fixed[b], data[at : at + n])[0], at + n
    if b in (0xCA, 0xCB):
        n = 4 if b == 0xCA else 8
        return data[at : at + n], at + n
    sized = {0xC4: 1, 0xC5: 2, 0xC6: 4, 0xD9: 1, 0xDA: 2, 0xDB: 4, 0xDC: 2, 0xDD: 4, 0xDE: 2, 0xDF: 4}
    if b in sized:
        size = int.from_bytes(data[at : at + sized[b]], "big")
        at += sized[b]
    else:
        size = b & (0x1F if 0xA0 <= b < 0xC0 else 0x0F)
    if 0xA0 <= b < 0xC0 or b in (0xD9, 0xDA, 0xDB, 0xC4, 0xC5, 0xC6):
        return data[at : at + size], at + size
    out = []
    for _ in range(2 * size if b < 0x90 or b >= 0xDE else size):
        item, at = value(data, at)
        out.append(item)
    if b < 0x90 or b >= 0xDE:
        return dict(zip(out[::2], out[1::2])), at
    return out, at


def rows_of(save):
    # The rows of a file of the package `save` with the one section `rows`.
    head = b"RSAV\x01\x04rows"
    assert save.startswith(head), save[:20]
    size = int.from_bytes(save[len(head) : len(head) + 4], "little")
    start = len(head) + 4
    rows, end = value(save, start)
    assert end == start + size, (end, size)
    return rows


def joined(data):
    # The rows of a file of items, as `Level.of_parts` makes them.
    count = int.from_bytes(data[5:9], "little")
    at, rows = 9, []
    for _ in range(count):
        line, size = struct.unpack("<II", data[at : at + 8])
        first = len(rows)
        for row in rows_of(data[at + 8 : at + 8 + size]):
            row = {**row, b"number": row[b"number"] + first}
            if row[b"line"] >= OWN_LINE:
                row[b"line"] += line - OWN_LINE
            row[b"owner"] = shifted(row[b"owner"], first)
            rows.append(row)
        at += 8 + size
    assert at == len(data)
    return rows


def shifted(owner, first):
    # `Level` is a text, `Row(n)` a map or a list with the number inside.
    if isinstance(owner, dict):
        return {k: shifted(v, first) for k, v in owner.items()}
    if isinstance(owner, list):
        return [shifted(v, first) for v in owner]
    return owner + first if isinstance(owner, int) else owner


class Site:
    def __init__(self, boink, roc):
        self.boink, self.roc, self.bad = boink, roc, []
        self.script = os.path.join(WORK, "roc.sh")
        shutil.rmtree(WORK, ignore_errors=True)
        shutil.copytree(os.path.join(HERE, "items"), WORK, ignore=shutil.ignore_patterns(".boink"))
        shutil.copy(os.path.join(BOINK, "tests/rocl/arena/Arena.rocl"), WORK)
        shutil.copy(os.path.join(BOINK, "tests/rocl/parts/Walls.rocl"), WORK)
        write(self.script, f'#!/bin/sh\nexec "{roc}" "$@"\n')
        os.chmod(self.script, 0o755)
        # The build puts the state of the build into LIVE before it starts roc.
        said = subprocess.run([boink, "build", "--dev-keep", f"--roc={roc}", os.path.join(WORK, "app.roc"), "--output=" + os.path.join(WORK, "app.wasm")], cwd=BOINK, capture_output=True, text=True)
        if not os.path.exists(os.path.join(LIVE, "Site.built")):
            sys.exit(said.stdout + said.stderr)
        self.said = said

    def emit(self, roc):
        # The exit code, the text, and the seconds.
        write(os.path.join(LIVE, "live.roc"), "")
        start = time.time()
        done = subprocess.run([self.boink, "emit", "--app=" + os.path.join(WORK, "app.roc"), f"--roc={roc}", "--live"], cwd=BOINK, capture_output=True, text=True)
        return done.returncode, done.stdout + done.stderr, time.time() - start

    def rows(self, module):
        return read(os.path.join(LIVE, "assets", module + ".rows"))

    def compiled(self):
        # The lines of the items in the last program. None: it was a program for a whole file, or none ran.
        text = read(os.path.join(LIVE, "live.roc")).decode()
        found = re.search(r"\.parts\(\[(.*)\]\)", text)
        return [int(n) for n in re.findall(r"line: (\d+)", found[1])] if found else ([] if text == "" else None)

    def look(self, what, module="Site", lines=None):
        # Both runs. `lines`: the items that the first one must compile. Any number of them with None.
        code, text, _ = self.emit(self.roc)
        seen = self.compiled()
        first = self.rows(module)
        whole_code, whole_text, _ = self.emit(self.script)
        whole = self.rows(module)
        if (code, text) != (whole_code, whole_text):
            self.bad.append(f"{what}: exit {code}, and {whole_code} with the whole file\n{text}\nnot\n{whole_text}")
        elif code == 0 and not first.startswith(b"BITM1"):
            self.bad.append(f"{what}: the store was not used")
        elif code == 0 and joined(first) != rows_of(whole):
            self.bad.append(f"{what}: other rows than the whole file has")
        if lines is not None and seen != lines:
            self.bad.append(f"{what}: compiled the items of the lines {seen}, not {lines}")
        return code


def line_of(text, part):
    return text[: text.index(part)].count("\n") + 1


# What an edit replaces, with what, and the items that it renews, by a part of their line.
EDITS = [
    ("a number", "box(0.3).at(3, 0.3, 3)", "box(0.3).at(4, 0.3, 3)", ["box(0.3)"]),
    ("a blank line before all", "\tThing.wall(20,", "\n\tThing.wall(20,", []),
    ("a comment", "\tother = hut(2)", "\t# west\n\tother = hut(2)", []),
    ("a new item", "\tother = hut(2)", "\tbox(3)\n\tother = hut(2)", ["box(3)"]),
    ("an item goes", "\tother = hut(2).at(6, 0, far)\n", "", []),
    ("a new name", "\tother = hut(2)", "\tthird = hut(2)", ["third"]),
    ("a thing inside", "box(0.2).at(0, 0.3, 0)", "box(0.2).at(0, 0.4, 0)", ["home ="]),
    ("the for", "in 0.U64..<3", "in 0.U64..<4", ["for i"]),
    ("the else", "box(0.1)", "box(0.2)", ["if size"]),
    ("the let", "let far = 9", "let far = 8", ["home =", "other ="]),
    ("a helper", "hx: s * size", "hx: s", ["home =", "box(0.4)", "if size", "box(0.3)"]),
    ("a value below a helper", "size = 0.5", "size = 0.6", ["home =", "box(0.4)", "if size", "box(0.3)"]),
    ("a helper with items", "Thing.wall(w, 1, 0.1)", "Thing.wall(w, 1, 0.2)", ["home =", "other ="]),
    ("a part that no item needs", "unused = 1", "unused = 2", []),
]


def check_edits(site, path, base):
    # The value of the build needs no file, so the store starts with another one.
    write(path, base.replace("unused = 1", "unused = 0"))
    site.look("the start")
    for what, old, new, renewed in EDITS:
        assert base.count(old) == 1, old
        text = base.replace(old, new)
        write(path, text)
        site.look(what, lines=[line_of(text, "\t" + part) for part in renewed])
        # Back: all is in the store.
        write(path, base)
        site.look(what + ", back", lines=[])


def random_level(rng):
    # The text of Site.rocl with other items. Its head and its end stay.
    base = read(os.path.join(HERE, "items/Site.rocl")).decode()
    start, end = base.index("\tThing.wall(20,"), base.index("\nbuilt :")
    head, tail = base[:start], base[end:]
    names = iter(rng.sample([f"n{i}" for i in range(60)], 60))
    n = lambda: rng.choice([1, 2, 3, 0.5, 7.25])
    named = lambda text: f"{next(names)} = {text}" if rng.random() < 0.5 else text

    def thing():
        return rng.choice([f"box({n()})", f"hut({n()})", f"Thing.wall({n()}, 1, {n()})", f"Thing.spawn(Kind.Crate({{ hp: {rng.randint(1, 9)} }}))", f"Parts.post({n()})"]) + f".at({n()}, {n()}, -{n()})"

    def item(depth):
        tabs = "\t" * depth
        roll = rng.random()
        inner = lambda: "".join(item(depth + 1) for _ in range(rng.randint(1, 2)))
        if depth < 4 and roll < 0.12:
            return f"{tabs}for i in 0.U64..<{rng.randint(0, 3)}\n{inner()}"
        if depth < 4 and roll < 0.24:
            return f"{tabs}if size > {rng.choice([0.1, 1])}\n{inner()}{tabs}else\n{inner()}"
        if depth < 4 and roll < 0.4:
            return f"{tabs}{named(thing())}\n{inner()}"
        if roll < 0.5:
            return f"{tabs}{thing()}.copies({rng.randint(0, 3)}, (1, 0, {n()}))\n"
        return f"{tabs}{named(thing())}\n"

    return head, [item(1) for _ in range(12)], tail


def check_random(site, path, edits, seed):
    rng = random.Random(seed)
    head, items, tail = random_level(rng)
    for i in range(edits):
        for _ in range(rng.randint(1, 3)):
            roll, at = rng.random(), rng.randrange(len(items))
            if roll < 0.25:
                items.insert(at, rng.choice(random_level(rng)[1]))
            elif roll < 0.4 and len(items) > 1:
                items.pop(at)
            elif roll < 0.6:
                items.insert(rng.randrange(len(items)), items.pop(at))
            elif roll < 0.7:
                items.insert(at, "\n\t# a note\n")
            elif roll < 0.8:
                items[at] = re.sub(r"\bn\d+ = ", lambda _: f"m{rng.randrange(10**6)} = ", items[at])
            elif roll < 0.9:
                items[at] = re.sub(r"\((\d)", lambda m: f"({(int(m[1]) + 1) % 9 + 1}", items[at], count=1)
            else:
                old = re.search(r"size = [\d.]+", head)[0]
                head = head.replace(old, rng.choice(["size = 0.5", "size = 0.25", "size = 2"]))
        # A name can be there twice after an insert.
        seen, text = set(), "".join(items)
        text = re.sub(r"\b([nm]\d+) = ", lambda m: "" if m[1] in seen else seen.add(m[1]) or m[0], text)
        write(path, head + text + tail)
        if site.look(f"random edit {i} of the seed {seed}") != 0:
            site.bad.append(f"random edit {i} of the seed {seed} is no good level")
            break


def check_store(site, path, base):
    write(path, base)
    store = os.path.join(LIVE, "Site.items")
    site.look("the store is whole")
    whole = read(store)
    middle = len(whole) // 2
    spoiled = {"empty": b"", "cut": whole[:-1], "half": whole[:middle], "one bit": whole[:middle] + bytes([whole[middle] ^ 1]) + whole[middle + 1 :], "another file": read(os.path.join(LIVE, "Site.built"))}
    for what, data in spoiled.items():
        write(store, data)
        site.look(f"the store is {what}")
        site.look(f"the store was {what}", lines=[])
    write(store, whole)
    site.look("the store is back", lines=[])

    # The same length and the same times.
    stat = os.stat(path)
    write(path, base.replace("box(0.3).at(3,", "box(0.3).at(5,"))
    os.utime(path, ns=(stat.st_atime_ns, stat.st_mtime_ns))
    site.look("an edit with the time and the length of before", lines=[line_of(base, "\tbox(0.3)")])
    write(path, base)


def count_all(base):
    # The items at the top of `site`, but for those that are equal to another one.
    return len(re.findall(r"^\t(?!let|else|Thing\.wall\(w|lamp)\S", base[base.index("site = Level") : base.index("\nbuilt :")], re.M))


def check_foreign(site, path, base):
    # Each of these must renew all items of Site.rocl.
    every = count_all(base)

    def renews_all(what, roc):
        code, text, _ = site.emit(roc)
        if code != 0 or len(site.compiled() or []) != every:
            site.bad.append(f"{what}: exit {code}, compiled the items of the lines {site.compiled()}, not all {every}\n{text}")
        site.look(what)

    write(path, base)
    site.look("before")
    # A build copies the modules of the app, and `emit --live` reads the copy.
    for name, old, new in ((".boink/app/Parts.roc", b"step = 2", b"step = 3"), ("own/Own.roc", b"depth = 20", b"depth = 21")):
        file = os.path.join(WORK, name)
        text = read(file)
        assert text.count(old) == 1, old
        write(file, text.replace(old, new))
        renews_all(f"{name} changed", site.roc)
        write(file, text)

    copy = os.path.join(WORK, "other-roc")
    shutil.copy(site.roc, copy)
    with open(copy, "ab") as f:
        f.write(b"\0")
    site.emit(site.roc)
    renews_all("another compiler", copy)


FAULTS = [
    ("a size below 0", "box(0.3).at(3", "box(-0.3).at(3"),
    ("a type", "box(0.3).at(3", 'box("a").at(3'),
    ("a name that is not there", "box(0.3).at(3", "bax(0.3).at(3"),
    ("a part that no item needs", "unused = 1", 'unused = "a"'),
    ("the type of the built level", "built : Level.Built(Kind)", "built : Level.Built(U8)"),
    ("two names", "\tother = hut", "\thome = hut"),
]


def check_faults(site, path, base):
    for what, old, new in FAULTS:
        assert base.count(old) == 1, old
        write(path, base.replace(old, new))
        code = site.look(what)
        if code == 0 and what != "two names":
            site.bad.append(f"{what}: exit 0")
        write(path, base)
        site.look(what + ", and right again", lines=[])


def main():
    if len(sys.argv) not in (3, 4, 5):
        sys.exit("usage: items.py BOINK ROC [EDITS] [SEED]")
    boink, roc = map(os.path.abspath, sys.argv[1:3])
    edits, seed = int(sys.argv[3]) if len(sys.argv) > 3 else 40, int(sys.argv[4]) if len(sys.argv) > 4 else 1
    site = Site(boink, roc)
    path = os.path.join(WORK, "Site.rocl")
    base = read(path).decode()
    for module, old, new in (("Arena", "at(8, 0.55, 8)", "at(7, 0.55, 8)"), ("Walls", "wall(4)", "wall(5)")):
        file = os.path.join(WORK, module + ".rocl")
        text = read(file).decode()
        write(file, text.replace(old, new))
        site.look(module, module)
        write(file, text.replace(old, new).replace("import phys.Phys", "\nimport phys.Phys"))
        site.look(module + " with other lines", module)
        write(file, text)
        site.look(module + " again", module)
        # As after a build. Else each run looks at this level too, and `compiled` tells its items.
        write(os.path.join(LIVE, "assets", module + ".rows"), "")
    check_edits(site, path, base)
    check_store(site, path, base)
    check_foreign(site, path, base)
    check_faults(site, path, base)
    check_random(site, path, edits, seed)
    print("\n".join(site.bad) if site.bad else f"live items: the rows of the store are those of the whole file, also after {edits} random edits (seed {seed})")
    sys.exit(1 if site.bad else 0)


if __name__ == "__main__":
    main()
