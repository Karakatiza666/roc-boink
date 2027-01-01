# The cost of the optional parts of `Kit` for a game that does not have them. A game must have only the
# parts that it uses, so this builds tests/rocco/kit/APP.roc, which has none of `parts`, with the package
# and again with each part taken out of the package: its field, its code and its state. The wasm (code and
# data) may differ by the limit of the part. kit/app.roc has two specs, and there each field costs more.
# Run by the ci.sh step `rocco` (it fetches rocconstein first); alone:
# python3 -I tests/rocco/parts.py [ROC] [APP] [PART ...]
# A part that costs more breaks one of the rules at `Spec` in Kit.roc. A new optional part of `Kit` with
# code or state gets a function here.
import os, re, shutil, subprocess, sys

roc = sys.argv[1] if len(sys.argv) > 1 else "tools/roc/roc"
app = sys.argv[2] if len(sys.argv) > 2 else "cove_app"
work = os.path.join(".tmp", "rocco-parts")


def swap(text, old, new):
    if text.count(old) != 1:
        sys.exit(f"rocco parts: NOT APPLIED: {text.count(old)} times: {old[:100]}")
    return text.replace(old, new)


# Without the definition `name` of the top level, and its comment.
def drop(text, name):
    start = text.index(f"\n{name} : ") + 1
    begin = text.rfind("\n\n", 0, start) + 2
    return text[:begin] + text[text.index("\n\n", start) + 2:]


# Without the block `match .?NAME { .. }` of Kit.roc whose branch `Ok(part)` starts with `body`.
def unmatched(kit, name, body):
    kit, count = re.subn(rf"\n(\t+)match \w+\.\?{name} \{{\n\t+Ok\(part\) => (?:\{{\n\t+)?{re.escape(body)}.*?\n\1\}}", "", kit, count=1, flags=re.S)
    if count != 1:
        sys.exit(f"rocco parts: NOT APPLIED: {name}: {body}")
    return kit


# Without a part in `made_rest!`.
def unmade(kit, name):
    return unmatched(kit, name, "(part.make!)")


# Without a part in the early request for the pipelines (`shapes_of`).
def unasked(kit, name):
    return unmatched(kit, name, "$all = ")


# Without a field of the spec.
def unfield(kit, name):
    return re.sub(rf"\n\t\t{name} \?: [^\n]*", "", kit, count=1)


def view(files):
    kit = swap(unfield(files["Kit.roc"], "view"), "viewed(spec, game1, acts.first, i)", "game1")
    files["Kit.roc"] = drop(kit, "viewed")


def passes(files):
    kit = swap(unfield(files["Kit.roc"], "passes"), "passed(spec, viewed(spec, game1, acts.first, i), x.post, i)", "(viewed(spec, game1, acts.first, i), x.post)")
    files["Kit.roc"] = drop(kit, "passed")


def objects(files):
    kit = unmade(unfield(files["Kit.roc"], "objects"), "objects")
    kit = swap(kit, "with_objects(spec, k.game.user, w1)", "w1")
    kit = swap(kit, "with_objects(spec, k.game.user, user)", "user")
    start = kit.index("	## The GPU objects of the game itself. Make")
    kit = kit[:start] + kit[kit.index("	## The heights of a whole land in the world. Make", start):]
    kit = swap(kit, "match spec.?objects {\n\t\tOk(part) => (part.keep)(old, new)\n\t\tErr(MissingField) => new\n\t}", "new")
    files["Kit.roc"] = kit.replace("import RoccoObjects\n", "")


def heights(files):
    kit = unfield(files["Kit.roc"], "heights")
    kit = swap(kit, "\tmatch spec.?heights {\n\t\tOk(part) => (part.keep)(old, next)\n\t\tErr(MissingField) => next\n\t}\n", "\tnext\n")
    kit = unmatched(unmatched(kit, "heights", "(part.start!)"), "heights", "(part.join!)")
    kit = swap(kit, "match spec.?heights {\n\t\t\t\t\tOk(part) => (part.idle)(k, i)\n\t\t\t\t\tErr(MissingField) => Kit.idle(k, i)\n\t\t\t\t}", "Kit.idle(k, i)")
    start = kit.index("	## The heights of a whole land in the world. Make")
    kit = kit[:start] + kit[kit.index("	## A frame that is about to be drawn", start):]
    for name in ("with_user",):
        kit = drop(kit, name)
    files["Kit.roc"] = kit.replace("import RoccoHeights\n", "").replace("import terrain.HeightTable\n", "")


def net(files):
    kit = swap(unfield(files["Kit.roc"], "net"), "(online, asks) = netted(spec, k0, i)", "(online, asks) = (k0, False)")
    start = kit.index("	## Keep the line of the room in `net`")
    kit = kit[:start] + kit[kit.index("	## Start a new game with this world.", start):]
    kit = re.sub(r"\n\t\t# Two calls, so that.*?\n\t\t\t\}\n", " i.mail.told(k, f)\n", kit, count=1, flags=re.S)
    kit = re.sub(r"(spec\.\?told\.is_ok\(\) and )\(\n.*?\n\t\)\n", r"\1i.mail.told(False, |_, _| True)\n", kit, count=1, flags=re.S)
    files["Kit.roc"] = drop(drop(kit, "netted"), "mode_of")


def troops(files):
    kit = swap(unfield(files["Kit.roc"], "troops"), "extra: timed(spec, extra, game, alpha, Box.unbox(rules).step_ns)", "extra")
    kit = swap(kit, "trooped(spec, seen.extra, seen.stage, seen.library, art)", "(seen.extra, seen.stage)")
    kit = unasked(swap(kit, "\tmade_troops!(screen, config, spec)?\n", ""), "troops")
    kit = swap(kit, ".concat(crowds.map(|t| t.casters(library)))", "")
    kit = swap(kit, "figure = k.extra.get().crowds.map(|c| c.absent()).find_first(|id| id != 0) ?? 0", "figure = 0.U32")
    for name in ("timed", "trooped", "made_troops!", "begin_troops", "draw_troops", "make_troops!"):
        kit = drop(kit, name)
    kit = re.sub(r"\n(\t+)crowds: match spec\.\?troops \{.*?\n\1\},", "", kit, count=1, flags=re.S)
    start = kit.index("	## The crowds of the package `troops`. Make")
    kit = kit[:start] + kit[kit.index("	## The debug panel of the package", start):]
    show = files["Show.roc"]
    start = show.index("	## The figures of a store, for a crowd")
    show = show[:start] + show[show.index("	## The plain things of a level", start):]
    show = show[:show.index("no_troops : Str")].replace("?? [], crowds, panels }", "?? [], panels }").replace("no_crowd : Troops\nno_crowd = Troops.none\n", "")
    extra = files["Extra.roc"].replace("crowds : List(Troops), ", "").replace("crowds: [], ", "").replace(" and parts.crowds.is_empty()", "")
    for name, text in (("Kit.roc", kit), ("Show.roc", show), ("Extra.roc", extra)):
        text = text.replace("{ grounds, crowds, panels", "{ grounds, panels")
        files[name] = re.sub(r"import troops\.\w+\n", "", text)
    files["RoccoMade.roc"] = swap(files["RoccoMade.roc"], "crowds: [], ", "")


def water(files):
    kit = files["Kit.roc"].replace(", water ?: Kit.WaterPart(s)", "").replace(", water ?: Kit.WaterPart(Kit(w, a, ev, c))", "")
    kit = re.sub(r"\n\t\tmatch fixed\.\?water \{.*?\n\t\t\}\n", "\n\t\t{ cells, zone, from, ground: soil }\n", kit, count=1, flags=re.S)
    start = kit.index("	## The water of `terrain`, for the field")
    kit = kit[:start] + kit[kit.index("	## The crowds of the package `troops`. Make", start):]
    kit = drop(unasked(unmade(kit, "water"), "water"), "make_water!")
    show = files["Show.roc"]
    start = show.index("	## The water on the ground, after `terrain`")
    show = show[:start] + show[show.index("	## Write a part of the paint of the ground again", start):]
    files["Kit.roc"], files["Show.roc"] = (text.replace("import terrain.Water\n", "") for text in (kit, show))


# The most bytes that a part costs a game without it. `troops` has more: the functions that free its
# lists are in each game, because its state is in the type of the model.
parts = {"view": (view, 200), "passes": (passes, 200), "objects": (objects, 200), "heights": (heights, 200), "net": (net, 200), "troops": (troops, 700), "water": (water, 200)}


def sections(wasm):
    data, at, sizes = open(wasm, "rb").read(), 8, {}
    while at < len(data):
        kind, size, shift = data[at], 0, 0
        while True:
            at += 1
            size |= (data[at] & 127) << shift
            shift += 7
            if data[at] < 128:
                break
        sizes[kind] = sizes.get(kind, 0) + size
        at += 1 + size
    return sizes[10] + sizes.get(11, 0)


def copied(source, target, paths):
    shutil.copytree(source, target)
    for name in os.listdir(target):
        if name.endswith(".roc"):
            path = os.path.join(target, name)
            text = open(path).read()
            for old, new in paths:
                text = text.replace(old, new)
            open(path, "w").write(text)


def size_of(name, take_out):
    d = os.path.join(work, name)
    shutil.rmtree(d, ignore_errors=True)
    copied(os.path.join("packages", "rocco"), os.path.join(d, "rocco"), [('"../core/', '"../../../../packages/core/'), ('"../devmode/', '"../../../../packages/devmode/'), ('"../../.tmp/rocconstein/', '"../../../rocconstein/')])
    copied(os.path.join("tests", "rocco", "kit"), os.path.join(d, "kit"), [('"../../../packages/rocco/', '"../rocco/'), ('"../../../packages/', '"../../../../packages/'), ('"../../../platforms/', '"../../../../platforms/'), ('"../../../.tmp/rocconstein/', '"../../../rocconstein/')])
    if take_out:
        files = {f: open(os.path.join(d, "rocco", f)).read() for f in ("Kit.roc", "Show.roc", "Extra.roc", "RoccoMade.roc")}
        take_out(files)
        for f, text in files.items():
            open(os.path.join(d, "rocco", f), "w").write(text)
    wasm = os.path.join(d, "app.wasm")
    r = subprocess.run([roc, "build", "-j1", "--specialize=yes", "--opt=speed", "--no-cache", "--target=wasm32", "--wasm-stack-size=1048576", "--output=" + wasm, os.path.join(d, "kit", app + ".roc")], capture_output=True, text=True)
    out = r.stdout + r.stderr
    if not os.path.exists(wasm) or re.search(r"\b[1-9]\d* errors?\b", out):
        sys.exit(out[-3000:] + f"\nrocco parts: {app}.roc did not build ({name})")
    return sections(wasm)


chosen = sys.argv[3:] or list(parts)
whole = size_of("all", None)
print(f"{app}: {whole} bytes with all parts in the package", flush=True)
bad = 0
for name in chosen:
    take_out, limit = parts[name]
    cost = whole - size_of(name, take_out)
    ok = cost <= limit
    bad += not ok
    print(f"{'PASS' if ok else 'FAIL'} {app}: {name} costs a game without it {cost} bytes (limit {limit})", flush=True)
shutil.rmtree(work, ignore_errors=True)
print(f"rocco parts: {len(chosen) - bad} of {len(chosen)} within the limit")
sys.exit(1 if bad else 0)
