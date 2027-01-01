#!/usr/bin/env python3
# The program `rocl` (programs/rocl) on files and with the compiler.
#   python3 -I tests/rocl/program.py ROC ENGINE [--golden]
# ENGINE is a checkout of rocconstein. Work files: .tmp/rocl-program/.
#
# | Case | Check |
# | --- | --- |
# | check --json | the output for four faults is program.json. --golden writes it |
# | check | each fault of plugin.py that has one error, at its place |
# | fmt | all .rocl files here and in the author document: twice gives the same bytes, and the items stay |
# | damaged files | cut and changed files give messages: no crash, and `fmt` does not write them |
# | eval | the bytes go through `Level.of_rows` and give the rows of the constant, and a kind with no codec has a message |
# | many names | the memory of roc for 2,000 named things is less than 4 times that for 500 |
# | a bad compiler | one that dies, says nothing, or stops after a part of its output is an error with a text, never `0 errors` |
import importlib.util, json, os, random, re, resource, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
BOINK = os.path.dirname(os.path.dirname(HERE))
WORK = os.path.join(BOINK, ".tmp/rocl-program")
APP = os.path.join(WORK, "app")
GOLDEN = os.path.join(HERE, "program.json")
CODEC = ".{\n\tencoder_for : _\n\tparser_for : _\n}"

# One fault of the reader, one that roc finds, one that the types cannot find, and a warning.
GOLDEN_FAULTS = [
    ("&home.lamp", "&hoem.lamp"),
    ("Kind.Start", "Kind.Strat"),
    ("hx: 0.55", "hx: -0.55"),
    ("hut(3).at(-6, 0, -6)", "hut(3).turn(Y, 1).at(-6, 0, -6)"),
]


def plugin():
    # The faults and the examples of plugin.py.
    spec = importlib.util.spec_from_file_location("plugin", os.path.join(HERE, "plugin.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def read(path):
    with open(path, encoding="utf-8", newline="") as f:
        return f.read()


def write(path, text):
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)


def build(roc):
    out = os.path.join(WORK, "rocl")
    # `roc build` ends with code 2 when there are only warnings.
    done = subprocess.run([roc, "build", "--opt=dev", os.path.join(BOINK, "programs/rocl/main.roc"), "--output=" + out], capture_output=True, text=True)
    if done.returncode not in (0, 2):
        sys.exit(done.stdout + done.stderr)
    return out


def make_app(examples, files, engine):
    # A folder with the examples, their modules and an app that names the packages. It has a platform
    # that does not exist, because `rocl` must not need it.
    packages = {"assets": "assets", "cpu": "phys-cpu", "input": "input", "phys": "phys", "rb": "core", "save": "save", "scene": "scene", "sound": "sound"}
    os.makedirs(APP)
    lines = "".join(f'\t{name}: "{os.path.relpath(os.path.join(engine, "packages", folder), APP)}/main.roc",\n' for name, folder in packages.items())
    write(os.path.join(APP, "app.roc"), 'app [main] {\n\tpf: platform "../none/main.roc",\n' + lines + "}\n")
    for name, text in {**files, **examples}.items():
        write(os.path.join(APP, name), text)


class Program:
    def __init__(self, path, roc):
        self.path, self.roc = path, roc

    def run(self, *args, code=None):
        done = subprocess.run([self.path, *args, "--roc", self.roc], cwd=APP, capture_output=True, text=True, timeout=300)
        if done.returncode not in ((0, 1) if code is None else (code,)) or "crashed" in done.stderr:
            raise AssertionError(f"rocl {' '.join(args)}: exit {done.returncode}\n{done.stdout}{done.stderr}")
        return done.stdout


def check_golden(rocl, yard, is_new):
    reports = []
    for old, new in GOLDEN_FAULTS:
        write(os.path.join(APP, "Yard.rocl"), yard.replace(old, new, 1))
        out = rocl.run("check", "Yard.rocl", "--json")
        json.loads(out)
        reports.append(f"{old} -> {new}\n{out}")
    write(os.path.join(APP, "Yard.rocl"), yard)
    found = "\n".join(reports)
    if is_new:
        write(GOLDEN, found)
    return [] if found == read(GOLDEN) else [f"check --json: not program.json, but\n{found}"]


def check_faults(rocl, examples, faults):
    bad = []
    for name, old, new, place, errors, wanted in faults:
        path = os.path.join(APP, name + ".rocl")
        text = examples[name + ".rocl"]
        write(path, text.replace(old, new, 1))
        got = json.loads(rocl.run("check", name + ".rocl", "--json", code=1))
        write(path, text)
        first = [p for p in got["problems"] if p["severity"] == "error" and f"{p['line']}:{p['col']}" == place and p["file"] == name + ".rocl"]
        if not first or (errors is not None and got["errors"] != errors):
            bad.append(f"check {name}.rocl with `{new}`: not {errors} errors with one at {place}: {got}")
        for generated in ("$p1", ".boink"):
            if any(generated in p["text"] for p in got["problems"]):
                bad.append(f"check {name}.rocl with `{new}`: `{generated}` in the text: {got}")
    return bad


def tree(rocl, name):
    # The items without their lines.
    rows = json.loads(rocl.run("tree", name, "--json"))
    number = {row["line"]: i for i, row in enumerate(rows)}
    return [(number.get(r["owner"]), r["kind"], r["name"], re.sub(r"\s|,(?=[)\]}])", "", r["code"])) for r in rows]


def check_fmt(rocl, texts):
    bad = []
    for i, text in enumerate(texts):
        write(os.path.join(APP, "Old.rocl"), text)
        write(os.path.join(APP, "New.rocl"), text)
        rocl.run("fmt", "New.rocl", code=0)
        once = read(os.path.join(APP, "New.rocl"))
        rocl.run("fmt", "New.rocl", code=0)
        comments = lambda t: re.findall(r"#[^\n]*?(?=\s*$)", t, re.M)
        if read(os.path.join(APP, "New.rocl")) != once:
            bad.append(f"fmt of file {i}: another text the second time:\n{once}")
        if tree(rocl, "Old.rocl") != tree(rocl, "New.rocl") or comments(text) != comments(once) or rocl.run("diff", "Old.rocl", "New.rocl") != "no item changed\n":
            bad.append(f"fmt of file {i} changed more than the layout:\n{once}")
        if rocl.run("fmt", "--check", "New.rocl", code=0) != "":
            bad.append(f"fmt --check of file {i} names a formatted file")
    return bad


def damaged(texts, count):
    chance = random.Random(7)
    for _ in range(count):
        text = chance.choice(texts)
        for _ in range(chance.randint(1, 4)):
            at = chance.randrange(len(text))
            text = chance.choice([text[:at], text[:at] + text[at + chance.randint(1, 30):], text[:at] + chance.choice(["(", "}", '"', "\t", "\n", "&", "é", "\\\\", "#", "\r"]) + text[at:]])
            if not text:
                break
        yield text


def check_damaged(rocl, texts):
    bad = []
    for text in damaged(texts, 60):
        path = os.path.join(APP, "Bad.rocl")
        write(path, text)
        rocl.run("tree", "Bad.rocl")
        rocl.run("diff", "Yard.rocl", "Bad.rocl", "--json")
        # With no app, so that only the reader looks at the file.
        found = json.loads(rocl.run("check", "Bad.rocl", "--json", "--app", "Bad.rocl"))
        code = 1 if found["errors"] else None
        rocl.run("fmt", "Bad.rocl", code=code)
        if code and read(path) != text:
            bad.append(f"fmt changed a file with errors:\n{text}")
    os.remove(path)
    with open(path, "wb") as f:
        f.write(b"a = f(\xff)\n")
    rocl.run("check", "Bad.rocl", code=2)
    os.remove(path)
    return bad


ROWS_TEST = """import "MODULE.rows" as bytes : List(U8)
import MODULE
import assets.Look
import phys.Phys
import save.Save
import scene.Level

W : { rows : List(Level.Row(KIND)) }

lens = |w, b, f| {
	(a, c) = f(w.rows, b)
	({ rows: a }, c)
}

none : W
none = { rows: [] }

wanted = MODULE.built.rows()CHANGE

expect match Save.read([Save.value("rows", lens)], none, bytes) {
	Ok({ rows }) =>
		match Level.of_rows(rows) {
			Ok(level) => rows.len() > 5 and level.rows().map(Str.inspect) == wanted.map(Str.inspect)
			Err(_) => False
		}
	Err(_) => False
}
"""


def check_eval(rocl, roc, yard):
    bad = []
    header = read(os.path.join(APP, "app.roc"))
    as_text = ".map(|row| { ..row, kind: match row.kind {\n\tPlain => Plain\n\tKind(k) => Kind(Str.inspect(k))\n} })"
    with_codec = re.sub(r"^(Kind := \[.*\])$", lambda m: m[1] + CODEC, yard, count=1, flags=re.M)
    assert with_codec != yard
    # Module, the text of Yard.rocl, options, the type of a kind in the bytes, and the same change of the rows.
    for module, text, options, kind, change in [
        ("Yard", with_codec, [], "Yard.Kind", ""),
        ("Yard", yard, ["--kinds-as-text"], "Str", as_text),
        ("Arena", yard, [], "{}", ""),
    ]:
        write(os.path.join(APP, "Yard.rocl"), text)
        rocl.run("eval", module + ".rocl", "--out", module + ".rows", *options, code=0)
        # Beside the Roc modules that `rocl` made.
        folder = os.path.join(APP, ".boink/rocl")
        shutil.copy(os.path.join(APP, module + ".rows"), folder)
        test = ROWS_TEST.replace("MODULE", module).replace("KIND", kind).replace("CHANGE", change)
        if kind == "Str":
            test = test.replace("{ ..row, kind:", "{ number: row.number, at: row.at, name: row.name, line: row.line, owner: row.owner, body: row.body, look: row.look, kind:")
        write(os.path.join(folder, "RowsTest.roc"), test)
        dependencies = re.sub(r'\tpf: .*\n', "", header).replace('"../', f'"{APP}/../').split("{", 1)[1]
        write(os.path.join(folder, "main.roc"), "package [RowsTest] {" + dependencies)
        done = subprocess.run([roc, "test", "--no-cache", "RowsTest.roc", "--main=main.roc"], cwd=folder, capture_output=True, text=True)
        out = done.stdout + done.stderr
        if not re.search(r"^All \(\d+\) tests passed", out, re.M):
            bad.append(f"eval {module} {options}: {out[-3000:]}")
        os.remove(os.path.join(folder, "RowsTest.roc"))
    # An error of roc is at the line of the .rocl file.
    bench = next(n for n, line in enumerate(yard.split("\n"), 1) if line.startswith("\tbench = "))
    write(os.path.join(APP, "Yard.rocl"), re.sub(r"(\tbench = .*)", r"\1.att(1, 0, 0)", yard, count=1))
    done = subprocess.run([rocl.path, "eval", "Yard.rocl", "--kinds-as-text", "--out", "Bad.rows", "--roc", roc], cwd=APP, capture_output=True, text=True)
    out = done.stdout + done.stderr
    if f"Yard.rocl:{bench}:" not in out or "missing method" not in out:
        bad.append(f"eval Yard with `.att(`: not line {bench}: {out}")
    write(os.path.join(APP, "Yard.rocl"), yard)
    # The exact messages, on standard error: a tool reads the exit code and shows the rest.
    line = lambda name: 1 + next((i for i, l in enumerate(yard.split("\n")) if l.startswith(name + " =")), 0)
    for options, code, wanted in [
        ([], 3, f"Yard.rocl:{line('built')}:1: error: NO CODEC\n\tThe type `Yard.Kind`, of the kinds, cannot be written as bytes. End its declaration with `.{{ encoder_for : _ parser_for : _ }}`, each on a line of its own, or use --kinds-as-text.\n"),
        (["bench", "--kinds-as-text"], 1, "Yard.rocl:1:1: error: NO LEVEL\n\tThe file has no public constant `bench`.\n"),
        (["yard", "--kinds-as-text"], 1, f"Yard.rocl:{line('yard')}:1: error: NO ROWS\n\t`yard` has no rows. Give a constant of the type `Level.Built(..)`, such as `built = yard.build()`.\n"),
    ]:
        done = subprocess.run([rocl.path, "eval", "Yard.rocl", *options, "--roc", roc], cwd=APP, capture_output=True, text=True)
        if (done.returncode, done.stdout, done.stderr) != (code, "", wanted):
            bad.append(f"eval {options}: exit {done.returncode}, not {code}\n{done.stdout}{done.stderr}not\n{wanted}")
    # An error of the file itself, not of the generated program.
    write(os.path.join(APP, "Yard.rocl"), yard.replace("hx: 0.55", "hx: -0.55", 1))
    done = subprocess.run([rocl.path, "eval", "Yard.rocl", "--kinds-as-text", "--json", "--roc", roc], cwd=APP, capture_output=True, text=True)
    found = json.loads(done.stderr or "{}").get("problems", [])
    if done.returncode != 1 or len(found) != 1 or "the sizes of a body are above 0" not in found[0]["text"]:
        bad.append(f"eval of a bad size: exit {done.returncode}\n{done.stderr}")
    write(os.path.join(APP, "Yard.rocl"), yard)
    write(os.path.join(APP, "app.roc"), re.sub(r"\tsave: .*\n", "", header))
    done = subprocess.run([rocl.path, "eval", "Yard.rocl", "--roc", roc], cwd=APP, capture_output=True, text=True)
    if done.returncode != 2 or "--package save=" not in done.stderr:
        bad.append(f"eval with no package save: {done.returncode} {done.stderr}")
    write(os.path.join(APP, "app.roc"), header)
    return bad


def check_growth(rocl, roc):
    # The limit of the memory keeps a failure small.
    def cost(count, item):
        lines = ["import scene.Level", "import scene.Thing", "", "Kind := [Oak]", "", "yard : Level(Kind)", "yard = Level.new({})"]
        lines += [item % i for i in range(count)]
        write(os.path.join(APP, "Many.rocl"), "\n".join(lines) + "\n")
        rocl.run("check", "Many.rocl", code=0)
        child = subprocess.Popen([roc, "check", "--no-cache", "main.roc"], cwd=os.path.join(APP, ".boink/rocl"), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_AS, (6 << 30, 6 << 30)))
        _, status, used = os.wait4(child.pid, 0)
        child.returncode = os.waitstatus_to_exitcode(status)
        return {"MB": used.ru_maxrss // 1024, "s": used.ru_utime + used.ru_stime} if child.returncode in (0, 2) else None

    bad = []
    # With a read of the record `names` for each thing it was 266 MB and 2.5 GB. With each `for` in the
    # definition itself it was 0.9 s and 13.8 s of processor time.
    for what, unit, item in [("named things", "MB", "\tt%d = Thing.spawn(Kind.Oak).at(1, 0, 1)"), ("loops", "s", "\tfor k in 0.U64..<2\n\t\tThing.spawn(Kind.Oak).at(k.to_f32(), 0, %d)")]:
        small, large = cost(500, item), cost(2000, item)
        if not (small and large and large[unit] < 4 * small[unit]):
            bad.append(f"check of 500 and 2,000 {what}: {small} and {large}, not less than 4 times as much {unit}")
    os.remove(os.path.join(APP, "Many.rocl"))
    return bad


REPORT = "── ✗ type mismatch ─── main.roc:1:1\\n\\nBad.\\n\\n"
SUMMARY = "── 1 error and 0 warnings ─── main.roc\\n"
GOOD = "No errors found in 8ms for main.roc\\n"
CHECK, EVAL, FMT = ["check"], ["eval", "--kinds-as-text"], ["fmt", "--check"]
SILENT = "The compiler printed nothing."

# What the compiler does (a line of a shell script, or None for no compiler), the command of `rocl`, its
# exit code and what it says.
BAD_COMPILERS = [
    ("kill -KILL $$", CHECK, 1, ["ROC CRASHED", "was killed by the signal 9"]),
    (f"printf '{GOOD}'; kill -SEGV $$", CHECK, 1, ["ROC CRASHED", "was killed by the signal 11"]),
    ("exit 139", CHECK, 1, ["ROC CRASHED", "ended with the exit code 139"]),
    (f"printf '{REPORT}'; kill -SEGV $$", CHECK, 1, ["ROC CRASHED", "type mismatch"]),
    ("exit 0", CHECK, 1, ["ROC STOPPED", SILENT]),
    ("exit 1", CHECK, 1, ["ROC STOPPED", SILENT]),
    ("exit 2", CHECK, 1, ["ROC STOPPED", SILENT]),
    ("echo 'Failed to check main.roc: SystemResources'; exit 1", CHECK, 1, ["ROC STOPPED", "SystemResources"]),
    (f"printf '{REPORT}'; exit 1", CHECK, 1, ["type mismatch", "ROC STOPPED"]),
    (f"printf '{SUMMARY}'; exit 1", CHECK, 1, ["error: ROC\n"]),
    (None, CHECK, 1, ["NOT CHECKED", "cannot run"]),
    # A crash that does not come back with --no-cache is no error.
    (f"case \"$*\" in *--no-cache*) printf '{GOOD}' ;; *) kill -SEGV $$ ;; esac", CHECK, 0, ["\n0 errors, 0 warnings"]),
    ("kill -KILL $$", EVAL, 1, ["ROC CRASHED", "was killed by the signal 9"]),
    ("printf 00ff; kill -KILL $$", EVAL, 1, ["ROC CRASHED"]),
    ("printf 00ff.; kill -KILL $$", EVAL, 1, ["ROC CRASHED"]),
    ("printf 00ff; exit 0", EVAL, 1, ["NO ROWS"]),
    ("exit 0", EVAL, 1, ["NO ROWS", SILENT]),
    (None, EVAL, 2, ["cannot run"]),
    ("kill -KILL $$", FMT, 1, ["is not changed: roc fmt crashed"]),
    ("cat >/dev/null; exit 0", FMT, 1, ["is not changed: roc fmt printed nothing"]),
    (None, FMT, 1, ["is not changed: cannot run"]),
]


def check_bad_compilers(rocl):
    bad = []
    path = os.path.join(WORK, "bad_roc.sh")
    for body, command, code, wanted in BAD_COMPILERS:
        if os.path.exists(path):
            os.remove(path)
        if body is not None:
            write(path, f"#!/usr/bin/env bash\n{body}\n")
            os.chmod(path, 0o755)
        done = subprocess.run([rocl.path, *command, "Yard.rocl", "--roc", path], cwd=APP, capture_output=True, text=True, errors="replace", timeout=60)
        out = "\n" + done.stdout + done.stderr
        if done.returncode != code or not all(text in out for text in wanted):
            bad.append(f"{command[0]} with the compiler `{body}`: exit {done.returncode}, not {code} with {wanted}:{out}")
    return bad


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit("usage: program.py ROC ENGINE [--golden]")
    roc, engine = map(os.path.abspath, sys.argv[1:3])
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    shared = plugin()
    doc = shared.author_doc()
    blocks = {info: text for _, info, text in doc["blocks"](doc["read"](doc["DOC"])) if info and not info.startswith("in ")}
    examples = {name: text for name, text in blocks.items() if name.endswith(".rocl")}
    for folder in ("arena", "parts"):
        examples |= {name: read(os.path.join(HERE, folder, name)) for name in sorted(os.listdir(os.path.join(HERE, folder))) if name.endswith(".rocl")}
    modules = {name: text for name, text in blocks.items() if name.endswith(".roc") and name + "l" not in examples}
    make_app(examples, modules, engine)
    rocl = Program(build(roc), roc)
    texts = list(examples.values()) + [read(os.path.join(HERE, "every/Every.rocl"))]
    texts += [t.replace("\t", "  ") for t in texts] + [t.replace("\n", "\r\n") for t in texts]
    bad = check_golden(rocl, examples["Yard.rocl"], "--golden" in sys.argv)
    bad += check_faults(rocl, examples, [f for f in shared.FAULTS])
    bad += check_fmt(rocl, texts)
    bad += check_damaged(rocl, texts)
    bad += check_eval(rocl, roc, examples["Yard.rocl"])
    bad += check_growth(rocl, roc)
    bad += check_bad_compilers(rocl)
    print("\n".join(bad) if bad else f"rocl: {len(shared.FAULTS)} faults, {len(texts)} files formatted, 60 damaged files, the rows of 3 levels, 2,000 names, 2,000 loops and {len(BAD_COMPILERS)} bad compilers pass")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
