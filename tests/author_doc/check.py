#!/usr/bin/env python3
# The examples of docs/design/rocconstein-author-design.md against the packages.
#   python3 -I tests/author_doc/check.py ROC ENGINE [--faults]
# ROC is the compiler, ENGINE a checkout of rocconstein.
#
# | Block of the document | Check |
# | --- | --- |
# | ```roc NAME.roc | `roc check` and, with Checks.roc, `roc test` against the packages |
# | ```rocl NAME.rocl | its items are the `own` calls of the block NAME.roc: line, expression, name |
# | ```roc in PACKAGE/FILE.roc | these lines are in that file |
# | ```roc | the lines are part of a block with a name |
#
# --faults also puts faults into the examples. Each one must give the message that the document
# describes, or make the comparison fail.
import os, re, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
BOINK = os.path.dirname(os.path.dirname(HERE))
DOC = os.path.join(BOINK, "docs/design/rocconstein-author-design.md")
PACKAGES = {
    "assets": "assets", "cpu": "phys-cpu", "input": "input", "phys": "phys", "rb": "core", "scene": "scene",
    "sound": "sound",
}


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def squash(text):
    return re.sub(r"\s+", "", text)


def blocks(doc):
    return re.findall(r"^```(rocl?)(?: ([^\n]+))?\n(.*?)^```$", doc, re.M | re.S)


def closed(text):
    # Whether each bracket of the text has its partner. No example has a bracket in a string.
    code = re.sub(r"#.*", "", text)
    return sum(code.count(c) for c in "([{") <= sum(code.count(c) for c in ")]}")


def items(rocl):
    # The indented items: line, name, expression, and whether a `for` is around the item.
    found, loops, lines, i = [], [], rocl.split("\n"), 0
    while i < len(lines):
        first, line = i + 1, lines[i]
        i += 1
        depth = len(line) - len(line.lstrip("\t"))
        text = line.strip()
        if not text or text.startswith("#"):
            continue
        while not closed(text) or (depth and i < len(lines) and re.match(r"\t{%d,}\.[a-z]" % (depth + 1), lines[i])):
            text += "\n" + lines[i].strip()
            i += 1
        loops = [d for d in loops if d < depth]
        if text.startswith("for "):
            loops.append(depth)
        if depth == 0 or re.match(r"(for|if|let|else)\b", text):
            continue
        name = re.match(r"([a-z_]\w*) = ", text)
        found.append((first, name and name.group(1), text[name.end():] if name else text, bool(loops)))
    return found


def expected(item, names, turns):
    # `names`: the items with a name. `turns`: those in a `for`, which have a number for each turn.
    line, name, expr, looped = item

    def reference(m):
        head, *rest = m.group(1).split(".")
        if head in names:
            return f'Ref.of("{head}")' + (".nth(n1)" if head in turns else "") + "".join(f'.inner(Ref.of("{r}"))' for r in rest)
        return "at_" + "_".join([head, *rest])

    expr = re.sub(r"&([a-z_][\w.]*\w|[a-z])", reference, expr)
    named = f".named(Ref.of(\"{name}\"){'.nth(n1)' if looped else ''})" if name else ""
    return line, squash(expr + named)


def compare(name, rocl, roc):
    # The problems of one `.rocl` example against its Roc.
    own = re.split(r"\.own\((?=\d+, )", roc)[1:]
    wanted = items(rocl)
    names = {n for _, n, _, _ in wanted if n}
    turns = {n for _, n, _, looped in wanted if n and looped}
    bad = []
    if len(own) != len(wanted):
        bad.append(f"{name}: {len(wanted)} items, and {len(own)} calls of `own`")
    for item, call in zip(wanted, own):
        line, text = expected(item, names, turns)
        number, rest = call.split(", ", 1)
        rest = re.sub(r"^\{var\$p\d+=", "", squash(rest))
        if int(number) != line or not rest.startswith(text):
            bad.append(f"{name}:{line}: expected `own({line}, {text}`, found `own({number}, {rest[:80]}`")
    # A definition with no items is the same in both, apart from the indentation.
    start = 1
    for part in re.split(r"\n(?=\S)", rocl):
        end = start + part.count("\n") + 1
        owns = any(start <= line < end for line, _, _, _ in wanted)
        start = end
        if not owns and not part.startswith(("#", "state ", "import ")) and squash(part) not in squash(roc):
            bad.append(f"{name}: not in the Roc: {part.splitlines()[0]}")
    return bad


def package(folder, files, engine):
    for file, text in files.items():
        with open(os.path.join(folder, file), "w", encoding="utf-8") as f:
            f.write(text)
    shutil.copy(os.path.join(HERE, "Checks.roc"), folder)
    pin = re.search(r'roc: "(nightly-[^"]+)"', read(os.path.join(BOINK, "packages/core/main.roc"))).group(1)
    paths = {k: os.path.join(engine, "packages", v, "main.roc") for k, v in PACKAGES.items()}
    paths["core"] = os.path.join(BOINK, "packages/core/main.roc")
    deps = "".join(f'\t{n}: "{paths[n]}",\n' for n in sorted(paths))
    modules = ", ".join(["Checks"] + [n[:-4] for n in files])
    with open(os.path.join(folder, "main.roc"), "w") as f:
        f.write(f'package [{modules}] {{\n{deps}\troc: "{pin}",\n}}\n')


def run(roc, command, files, engine):
    # The output without the warnings `type shadowed` of the packages, and whether it passed.
    with tempfile.TemporaryDirectory() as folder:
        package(folder, files, engine)
        # With its cache, nightly 12-28 can end with a segmentation fault when a constant that crashed
        # is used in the constant of another module.
        done = subprocess.run([roc, command, "--no-cache", "main.roc"], cwd=folder, capture_output=True, text=True)
    parts = re.split(r"(?m)^(?=── )", done.stdout + done.stderr)
    shown = [p for p in parts if not p.startswith("── ● type shadowed")]
    problems = [p for p in shown if p.startswith(("── ✗", "── ●"))]
    return "".join(shown), done.returncode in (0, 2) and not problems


# File, text, fault, and the texts that the report must have.
FAULTS = [
    ("Yard.roc", "Look.ball(0.2, 0xFFA0_E0FF)", "Level.new({})", ["missing method", "to_thing_part", "own(12, Level.new"]),
    ("Yard.roc", "Kind.Start", "Kind.Strat", ["Kind.Strat", "invalid nominal tag"]),
    ("Yard.roc", "Kind.Start", "Strat", ["But the annotation says it should be"]),
    ("Yard.roc", "hx: 0.55", "hx: -0.55", ["compile time crash", "(line 20): the sizes of a body are above 0"]),
    ("Yard.roc", 'Ref.of("home").inner(Ref.of("lamp"))', 'Ref.of("lamp")', ["line 34, points to lamp, but 2 things of the level have that name"]),
    ("Yard.roc", "names.post.nth(0)", "names.hoem.nth(0)", ["does not have a field named hoem"]),
    ("Patrol.roc", "Do.wait(2)", "Do.wait(2).own(13, Do.wait(1))", ["line 13: the item above is a wait, which has no steps"]),
    ("Patrol.roc", "Do.wait(2)", "Do.wait(2).named(Yard.names.post)", ["missing method", "named"]),
    ("Crane.roc", "s1.luff, b", "s1.lufff, b", ["does not have a field named lufff"]),
    ("Crane.roc", '.own(24, Rope.between(Ref.of("trolley")', '.own(24, Rope.between(Ref.of("lamp")', ["the rope from lamp to mast (line 24): no part of the rig has the name lamp"]),
    ("Crane.roc", ".hinge(X, at_arm_luff)\n", "\n", ["(0, 3, 0): `limits` comes after a `hinge` or a `slide`"]),
]

TAMPERED = [
    ("Yard", "own(12, ", "own(13, "),
    ("Yard", '.named(Ref.of("post").nth(n1))', '.named(Ref.of("post"))'),
    ("Yard", "$p1 = $p1.own(17, Thing.spawn(Kind.Start).at(0, 1, -8))\n", ""),
    ("Yard", "ref(from)", "from"),
    ("Street", 'around: Ref.of("lamp").nth(n1)', 'around: Ref.of("lamp")'),
    ("Crane", "Z, at_arm_reach", "Z, at_arm_luff"),
]


def main():
    args = [a for a in sys.argv[1:] if a != "--faults"]
    if len(args) != 2:
        sys.exit("usage: check.py ROC ENGINE [--faults]")
    roc, engine = map(os.path.abspath, args)
    files, rocl, loose, bad = {}, {}, [], []
    for kind, info, text in blocks(read(DOC)):
        if kind == "rocl":
            rocl[info[:-5]] = text
        elif info.startswith("in "):
            folder, file = info[3:].split("/")
            root = os.path.join(BOINK, "packages") if folder == "rocco" else os.path.join(engine, "packages")
            if squash(text) not in squash(read(os.path.join(root, folder, file))):
                bad.append(f"{info[3:]} does not have the lines: {text.splitlines()[0]}")
        elif info:
            files[info] = text
        else:
            loose.append(text)
    whole = [squash(t) for t in files.values()]
    bad += [f"not part of a block with a name: {t.splitlines()[0]}" for t in loose if not any(squash(t) in w for w in whole)]
    if not rocl:
        bad.append("the document has no .rocl example")
    for name, text in rocl.items():
        bad += compare(name, text, files[name + ".roc"]) if name + ".roc" in files else [f"{name}.rocl has no Roc"]
    for command in ("check", "test"):
        out, passed = run(roc, command, files, engine)
        if not passed:
            bad.append(f"roc {command}:\n{out}")
    if "--faults" in sys.argv and not bad:
        for file, old, new, wanted in FAULTS:
            assert files[file].count(old) >= 1, old
            out, passed = run(roc, "check", {**files, file: files[file].replace(old, new, 1)}, engine)
            missing = [w for w in wanted if squash(w) not in squash(out)]
            if passed or missing:
                bad.append(f"fault `{new}` in {file}: the report has no {missing}\n{out}")
        for name, old, new in TAMPERED:
            assert old in files[name + ".roc"], old
            if not compare(name, rocl[name], files[name + ".roc"].replace(old, new, 1)):
                bad.append(f"{name}: the comparison does not see `{new}`")
    print("\n".join(bad) if bad else f"author document: {len(rocl)} .rocl examples and {len(files)} Roc modules pass")
    sys.exit(1 if bad else 0)


main()
