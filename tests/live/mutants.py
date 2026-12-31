# Mutants of packages/live/Live.roc: each edit must make an expect of the module fail.
#   python3 -I tests/live/mutants.py [ROC]
# Exits 1 when the module fails with no mutant, or when a mutant survives, does not apply or does not compile.
import os, re, shutil, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# As deep as packages/live, because its header has relative paths.
WORK = os.path.join(ROOT, ".tmp/live-mutants")
TESTS = "# ------------------------------------------------------------ tests"
MUTANTS = [
    ("a kept entity has the old row number", "with_row(e, new_number(new, row(e)) ?? row(e))", "with_row(e, row(e))"),
    ("the entities that stay go", "new_number(now, row(e)).is_err()", "new_number(now, row(e)).is_ok()"),
    ("no row is kept", "numbers: numbers.set(at, Ok(row.number)) ?? []", "numbers"),
    ("only the kind counts", "was.rest == row.rest and same_kind", "same_kind"),
    ("the kind does not count", "was.rest == row.rest and same_kind(was.kind, row.kind)", "was.rest == row.rest"),
    ("two new rows take one old row", "(Ok(was), Ok(Err(Gone))) if", "(Ok(was), Ok(_)) if"),
    ("walls enter, and things do not", "if (is_plain) entering else entering.append", "if (!is_plain) entering else entering.append"),
    ("the search does not go around the end", "if (at >= old.len()) 0 else at", "at"),
    ("a moved thing is the same", "MsgPack.encode({ at, name, body, look })", "MsgPack.encode({ name, body, look })"),
    ("the old level stays", "(config.start)(built, running.user)", "(config.start)((config.level)(running.user), running.user)"),
    ("before the first step, the rows of the build count as entered", "if (Game.tick(game) == 0) [] else (config.level)(game.user).rows()", "(config.level)(game.user).rows()"),
    ("the row after a new one enters too", "built.enter(acc, { first, count: 1 }", "built.enter(acc, { first, count: 2 }"),
    ("a table takes any file", "tables.find_first(|t| t.data.contains(name))", "tables.find_first(|_| True)"),
    ("a new build keeps the numbers of the old tables", "with_world(loaded, renew(config.tables, loaded.user))", "Ok(loaded)"),
    ("the numbers of an area are read as rows", "next = if name == shapes {", "next = if name != shapes {"),
    ("the game gets no changed boxes", "parts = old.changed(next)", "parts = next.changed(next)"),
    ("a map that the game refuses is taken", "set(world, next, parts)", "Ok(set(world, next, parts) ?? world)"),
    ("a cut goes up", "Ok(Up({ height: 0 - depth, bank }))", "Ok(Up({ height: depth, bank }))"),
    ("the heights of the text are lost", "heights.split_on(\",\").map_try(does_of)?", "[]"),
    ("a word that is no number is 0", "words.map_try(F32.from_str)", "Ok(words.map(|w| F32.from_str(w) ?? 0))"),
    ("bytes after the last item are no fault", "if (at == bytes.len()) Ok(parts) else", "if True Ok(parts) else"),
    ("a new build ignores the sections", "read: |base| Save.read_game((config.sections)({}), base, file),", "read: |base| Ok(base),"),
]


def test(roc, text):
    # (passes, what happened)
    with open(os.path.join(WORK, "Live.roc"), "w", encoding="utf-8") as f:
        f.write(text)
    done = subprocess.run([roc, "test", os.path.join(WORK, "Live.roc")], capture_output=True, text=True, timeout=600)
    out = done.stdout + done.stderr
    if re.search(r"^All \(\d+\) tests passed", out, re.M):
        return "passes"
    failed = re.search(r"^\s+(\d+) failed", out, re.M)
    return "fails" if failed and failed[1] != "0" else "does not compile\n" + out[-2000:]


def main():
    roc = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "tools/roc/roc"))
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    source = os.path.join(ROOT, "packages/live")
    with open(os.path.join(source, "main.roc"), encoding="utf-8") as f:
        header = f.read().replace('"../devmode', '"../../packages/devmode').replace('"../rocco', '"../../packages/rocco')
    with open(os.path.join(WORK, "main.roc"), "w", encoding="utf-8") as f:
        f.write(header)
    with open(os.path.join(source, "Live.roc"), encoding="utf-8") as f:
        code, tests = f.read().split(TESTS)
    bad = []
    if test(roc, code + TESTS + tests) != "passes":
        bad.append("the module fails with no mutant")
    for what, old, new in MUTANTS:
        if code.count(old) != 1:
            bad.append(f"{what}: `{old}` is {code.count(old)} times in the module")
            continue
        got = test(roc, code.replace(old, new) + TESTS + tests)
        if got != "fails":
            bad.append(f"{what}: survives, the test {got}")
    shutil.rmtree(WORK)
    print("\n".join(bad) if bad else f"live: {len(MUTANTS)} mutants fail")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
