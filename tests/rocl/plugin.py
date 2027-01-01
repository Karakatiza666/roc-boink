#!/usr/bin/env python3
# The plugin plugins/rocl with boink: an app with the .rocl examples of the author document.
#   python3 -I tests/rocl/plugin.py BOINK ROC ENGINE
# ENGINE is a checkout of rocconstein. Work files: .tmp/rocl-plugin/.
#
# | Case | Check |
# | --- | --- |
# | the examples and arena/ | `boink test` passes tests/author_doc/Checks.roc and arena/Same.roc: the bodies of prophunt3d and their state hashes |
# | parts/ | the same for parts/Twins.roc: an input map, buses, a behaviour and layers, against the same parts in Roc |
# | FAULTS | each report is at its line and column of the .rocl file, with these texts and this number of errors |
# | a crash, a repair, the same crash | the check with roc's cache has the same report (roc-lang/roc #15281) |
# | SHEDS | a crash of an item is at its own file, when another file has an item at the same line |
# | `boink lsp` | an error of the reader as you type, and errors of roc after a save, at the same places |
import importlib.util, os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
BOINK = os.path.dirname(os.path.dirname(HERE))
APP = os.path.join(BOINK, ".tmp/rocl-plugin")

# File, text, fault, the place of a report, the number of errors, and the texts that the output must have.
FAULTS = [
    ("Yard", "Look.ball(0.2, 0xFFA0_E0FF)", "Level.new({})", "12:3", 1, ["missing method", "Hint: a `Level` cannot be owned by a `Thing`."]),
    ("Yard", "Kind.Start", "Kind.Strat", "17:14", 1, ["invalid nominal tag", "[Crate({ hp: U32 }), "]),
    # Roc reports the annotation, and each item whose kind is right.
    ("Yard", "Kind.Start", "Strat", "15:1", 5, ["But the annotation says it should be"]),
    ("Yard", "hx: 0.55", "hx: -0.55", "20:2", 1, ["compile time crash", "built = yard.build()", "(line 20): the sizes of a body are above 0"]),
    ("Yard", "&home.lamp", "&lamp", "34:2", 1, ["compile time crash", "points to lamp, but 2 things of the level have that name"]),
    ("Yard", "&home.lamp", "&hoem.lamp", "34:56", None, ["UNKNOWN NAME", "The names are bench, home, lamp, mug, post."]),
    ("Yard", "at(8, 0.55, 8)", 'at(8, "x", 8)', "25:11", 1, ["type mismatch", "F32"]),
    ("Patrol", "Do.wait(2)", "Do.wait(2)\n\t\tDo.wait(1)", "13:3", 1, ["compile time crash", "line 13: the item above is a wait, which has no steps"]),
    ("Patrol", "Do.wait(2)", "rest = Do.wait(2)", "12:2", 1, ["missing method", "Hint: a `Do` cannot have a name."]),
    ("Crane", "&arm.luff", "&arm.lufff", "16:16", 1, ["does not have a field named lufff"]),
    # An input map.
    ("DotsKeys", "Key(Space)", "Key(Spce)", "26:23", 1, ["type mismatch", "Hint: Maybe Spce should be Space?"]),
    ("DotsKeys", "Act.Fire, Key(Space)", "Act.Fire, Stick(Right)", "26:2", 1, ["line 26: play binds two axes to fire, which has index 8."]),
    ("DotsKeys", ', ("press", Act.Press)', "", "43:2", 1, ["line 43: menu binds the action with index 13, which is not in the list of actions"]),
    ("DotsKeys", "\tBinding.on(Act.Press, Pad(Confirm)).pressed()\n", "", "48:8", 1, ["no context binds press. Bind it to a source, or to `Unbound`"]),
    ("DotsKeys", "Area(2)", "Area(3)", "49:8", 1, ["fire is bound to Area(3), and the list of areas has only 3."]),
    ("DotsKeys", "\tBinding.on(Act.Fire, Pad(South))", "\t\tBinding.on(Act.Fire, Pad(South))", "27:3", 1, ["Hint: a `Binding` cannot own items."]),
    # Buses: one with no owner, one with a name that another has, and a sound among them.
    ("Buses", '\t\tMix.Bus.new.called("weather")', 'weather = Mix.Bus.new.called("weather")', "16:8", 1, ["no bus of the mix has the name weather. The names are world, steps."]),
    ("Buses", 'called("steps")', 'called("weather")', "16:8", 1, ["two buses of the mix have the name weather"]),
    ("Buses", 'Mix.Bus.new.called("steps").gain(0.8)', "Sound.of({ id: 7 })", "7:3", 1, ["Hint: a `Sound` cannot be owned by a `Bus`."]),
    # Layers.
    ("Walls", '"people"', '"things"', "6:10", 1, ["the layer things is in the list twice"]),
    ("Walls", '"things", "view"]', '"things", "veiw"]', "9:66", 1, ["no layer veiw. The layers are things, people, view"]),
    # A behaviour.
    ("Round", "Job.Follow)", "Job.Folow)", "12:10", 1, ["invalid nominal tag", "[Call, Follow, Walk(U64)]"]),
    ("Round", "\t\tDo.act(Job.Call)\n\t\tDo.wait(1)\n\t\tDo.act(Job.Follow)\n", "", "9:2", 1, ["line 9: `seq`, `first` and `loop` need at least one step"]),
]
# A file with a prefab. Yard.rocl has an item at line 20 too, and none at line 60.
SHED = """import scene.Thing
{}
shed : F32 -> Thing(k)
shed = |h| Thing.new({{}})
	Thing.wall(1, h, 1)
	Thing.wall(1, {}, 1).at(0, 3, 0)
"""
# The empty lines before `shed`, its size, the text that uses it in Yard.rocl or app.roc, and the place.
SHEDS = [
    (14, "-2", "Yard.rocl", "Sheds.rocl:20:2", "built = yard.build()"),
    (54, "-2", "Yard.rocl", "Sheds.rocl:60:2", "built = yard.build()"),
    (14, "-2", "app.roc", "Sheds.rocl:20:2", "row = Level.new({}).things([Sheds.shed(4)]).build().len()"),
]
# What no report on a .rocl file has: the names that only the lowered module has.
GENERATED = ["$p1", ".boink/app"]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def author_doc():
    # The functions of tests/author_doc/check.py, whose last line runs it.
    return load("check", os.path.join(HERE, "check.py")).author_doc()


def write(name, text):
    with open(os.path.join(APP, name), "w", encoding="utf-8") as f:
        f.write(text)


def make_app(doc, engine):
    # The examples and their packages, as tests/author_doc/check.py has them, in an app with the plugin.
    # Returns the text of each .rocl file.
    files = {info: text for _, info, text in doc["blocks"](doc["read"](doc["DOC"])) if info and not info.startswith("in ")}
    names = [n[:-5] for n in files if n.endswith(".rocl")]
    shutil.rmtree(APP, ignore_errors=True)
    os.makedirs(APP)
    doc["package"](APP, {n: t for n, t in files.items() if n[:-4] not in names}, engine)
    header = doc["read"](os.path.join(APP, "main.roc"))
    os.remove(os.path.join(APP, "main.roc"))
    dependencies = [l for l in header.splitlines() if re.match(r"\t(?!roc:)\w+: ", l)]
    dependencies += [f'\thunt: "{engine}/examples/prophunt3d/hunt3/main.roc",', f'\thtml: "{BOINK}/packages/html/main.roc",', '\tpf: platform "../../platforms/web/main.roc",']
    write("app.roc", "app [Model, main] {\n" + "\n".join(dependencies) + """
}

import Checks
import core.App
import core.Ctx
import html.Html exposing [el, text]
import Same
import Twins
import Yard

Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, _| {}

view = el("p", [], [text("${Yard.built.len().to_str()} things")])
""")
    with open(os.path.join(HERE, "yard/Build.roc"), encoding="utf-8") as f:
        write("Build.roc", f.read().replace("../../../", "../../"))
    shutil.copytree(os.path.join(HERE, "yard/scenery"), os.path.join(APP, "scenery"))
    for folder in ("arena", "parts"):
        shutil.copytree(os.path.join(HERE, folder), APP, dirs_exist_ok=True)
        names += [n[:-5] for n in os.listdir(os.path.join(HERE, folder)) if n.endswith(".rocl")]
    found = {n: doc["read"](os.path.join(APP, n + ".rocl")) for n in names}
    assert len(found) >= 4
    return found


def problems(out, code, name, place, errors, wanted):
    found = [f"no `{w}`" for w in [f"{name}.rocl:{place}", *wanted] if w not in out]
    found += [f"`{g}` in the report" for g in GENERATED if g in out]
    if code == 0:
        found.append("the check passes")
    if errors is not None and not re.search(rf"^── {errors} errors? and 0 warnings", out, re.M):
        found.append(f"not {errors} errors")
    return found


def faulty(text, old, new):
    assert old in text, old
    return text.replace(old, new, 1)


def run(boink, roc, command="check"):
    done = subprocess.run([boink, command, "--roc=" + roc, os.path.join(APP, "app.roc")], cwd=BOINK, capture_output=True, text=True, timeout=600)
    out = done.stdout + done.stderr
    return out, done.returncode


def run_faults(boink, roc, rocl):
    bad = []
    for name, old, new, place, errors, wanted in FAULTS:
        write(name + ".rocl", faulty(rocl[name], old, new))
        out, code = run(boink, roc)
        found = problems(out, code, name, place, errors, wanted)
        bad += [f"{name}.rocl with `{new}`: {'; '.join(found)}\n{out}"] if found else []
        write(name + ".rocl", rocl[name])
    # The app uses `Yard.built` in a constant of its own, which this sequence needs.
    name, old, new, place, errors, wanted = FAULTS[3]
    for round, text in enumerate([faulty(rocl[name], old, new), rocl[name], faulty(rocl[name], old, new)]):
        write(name + ".rocl", text)
        out, code = run(boink, roc)
        found = [] if round == 1 and code in (0, 2) else problems(out, code, name, place, errors, wanted)
        bad += [f"crash, repair, crash, round {round}: {'; '.join(found)}\n{out}"] if found else []
    write(name + ".rocl", rocl[name])
    return bad


def run_sheds(boink, roc, rocl):
    # The fault of `hx` in Yard.rocl stays at Yard.rocl:20 when Sheds.rocl has an item at that line.
    bad, app = [], doc_read("app.roc")
    cases = [(*c, None) for c in SHEDS] + [(14, "2", "Yard.rocl", "Yard.rocl:20:2", "built = yard.build()", FAULTS[3])]
    for lines, size, user, place, definition, fault in cases:
        write("Sheds.rocl", SHED.format("\n" * lines, size))
        if user == "app.roc":
            write("app.roc", app.replace("import Yard\n", "import Yard\nimport Sheds\nimport scene.Level\n").replace("Yard.built.len()", "row") + "\n" + definition + "\n")
        else:
            text = faulty(rocl["Yard"], "hut(4)", "Sheds.shed(4)").replace("import scene.Level\n", "import Sheds\nimport scene.Level\n").replace("&home.lamp", "&lamp")
            text = text.replace("# A prefab is a function that gives a thing.\n", "")
            write("Yard.rocl", faulty(text, *fault[1:3]) if fault else text)
        out, code = run(boink, roc)
        name, at = place.split(".rocl:")
        found = problems(out, code, name, at, 1, ["This item crashed when the build ran this definition", definition, "sizes of a body are above 0"])
        found += ["a marked line"] if re.search(r"line \d{7}", out) else []
        bad += [f"Sheds.rocl with {size}, used in {user}: {'; '.join(found)}\n{out}"] if found else []
        write("Yard.rocl", rocl["Yard"])
        write("app.roc", app)
    os.remove(os.path.join(APP, "Sheds.rocl"))
    return bad


def doc_read(name):
    with open(os.path.join(APP, name), encoding="utf-8") as f:
        return f.read()


def places(diagnostics):
    return [(d["range"]["start"]["line"] + 1, d["range"]["start"]["character"] + 1) for d in diagnostics or []]


def run_lsp(boink, roc, rocl):
    client = load("client", os.path.join(BOINK, "tests/lsp/client.py"))
    os.makedirs(client.WORK, exist_ok=True)
    bad = []
    server = client.Server([boink, "lsp"], {"roc": roc})
    for name, old, new, place, errors, _ in FAULTS:
        path = os.path.join(APP, name + ".rocl")
        # One file is open at a time, so all diagnostics are of its text.
        server.open(path)
        while server.diagnostics(client.uri(path), 3):
            pass
        text = faulty(rocl[name], old, new)
        server.change(path, text, 2)
        if errors is not None:
            write(name + ".rocl", text)
            server.notify("textDocument/didSave", {"textDocument": {"uri": client.uri(path)}})
        got = server.diagnostics(client.uri(path), 300, source=None if errors is None else "boink check")
        if tuple(map(int, place.split(":"))) not in places(got):
            bad.append(f"boink lsp, {name}.rocl with `{new}`: nothing at {place}: {got}")
        write(name + ".rocl", rocl[name])
        server.close(path)
    server.stop()
    return bad


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: plugin.py BOINK ROC ENGINE")
    boink, roc, engine = map(os.path.abspath, sys.argv[1:])
    rocl = make_app(author_doc(), engine)
    out, _ = run(boink, roc, "test")
    bad = [] if re.search(r"^All \(\d+\) tests passed", out, re.M) else [f"boink test: {out}"]
    if not bad:
        bad = run_faults(boink, roc, rocl) + run_sheds(boink, roc, rocl) + run_lsp(boink, roc, rocl)
    print("\n".join(bad) if bad else f"rocl plugin: {len(rocl)} files and {len(FAULTS) + len(SHEDS) + 1} faults pass")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
