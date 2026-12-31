"""Each case below, compiled twice: as it is, and with its components in lib/ui/ under other names.

The second app has `import /lib/ui/Card as Pard` and `<Pard>` where the first has `<Card>`. The new
names are as long as the old ones, so every column holds. After the names are put back, the
modules, the reports of `boink explain` and the messages must be the same text. So slots, binds, focus
ids, effects, loads and cycles are found through the import.

Usage: alias.py <boink> <tests/boink> <work dir>
"""
import pathlib
import re
import shutil
import subprocess
import sys

CASES = """
comp_binds comp_bind_chain comp_props comp_static content_ok effect_comp effect_comp_nested
err_comp_bind err_component_cycle err_component_props err_effect_comp_nested err_focus_component
err_slot_args err_slot_missing_children err_slot_missing_named
err_slot_roots err_slot_unknown focus_dynamic_comp focus_ids match_comp slots slots_args slots_nested
slots_scope warn_effect_comp_cycle
""".split()

IMPORTS = re.compile(r"^import [A-Z]\w*$\n?", re.M)
SCRIPT = re.compile(r"<script(?![^>]*public)[^>]*>\n")


def alias(name):
    """`Card` to `Pard`: 13 letters on, so two names stay two names."""
    return chr((ord(name[0]) - 65 + 13) % 26 + 65) + name[1:]


def swap(text, names):
    for old, new in names.items():
        text = re.sub(rf"\b{old}\b", new, text)
    return text


def tags_of(text, names):
    return [n for n in names if re.search(rf"<{n}\b", text)]


def with_lines(text, lines):
    """`text` with `lines` at the start of its script."""
    if not SCRIPT.search(text):
        text = '<script lang="roc">\n</script>\n' + text
    return SCRIPT.sub(lambda m: m[0] + "".join(x + "\n" for x in lines), text, count=1)


def make(case, plain, moved):
    """Write both apps. The result: the components that were moved."""
    texts = {p.stem: p.read_text() for p in sorted(case.glob("*.boink"))}
    comps = [n for n, t in texts.items() if re.search(r"<script[^>]*\bcomponent\b", t)]
    names = {n: alias(n) for n in comps}
    assert not set(names.values()) & set(re.findall(r"\b[A-Z]\w*\b", "".join(texts.values()))), case.name
    for name, text in texts.items():
        text = IMPORTS.sub("", text)
        used = [n for n in tags_of(text, comps) if n != name]
        (plain / f"{name}.boink").write_text(with_lines(text, [f"import {n}" for n in used]))
        renamed = swap(text, {n: names[n] for n in used})
        to = moved / ("lib/ui" if name in comps else "") / f"{name}.boink"
        to.parent.mkdir(parents=True, exist_ok=True)
        to.write_text(with_lines(renamed, [f"import /lib/ui/{n} as {names[n]}" for n in used]))
    (moved / "app.roc").write_text("")
    return names


def put_back(text, names):
    text = text.replace("lib/ui/", "")
    text = re.sub(r"^import /\w+ as \w+$\n?", "", text, flags=re.M)
    return swap(text, {new: old for old, new in names.items()})


def normal(text):
    """Without the lines that must differ: the imports of components, and the source hash."""
    return re.sub(r"^(import [A-Z]\w*|## boink .*)$\n?", "", text, flags=re.M)


def main():
    boink, tests, work = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
    shutil.rmtree(work, ignore_errors=True)
    failed = False
    for name in CASES:
        plain, moved = work / name / "plain", work / name / "moved"
        plain.mkdir(parents=True)
        moved.mkdir()
        names = make(tests / name, plain, moved)
        if not names:
            sys.exit(f"  FAIL lib_alias {name}: the case has no component")
        for file in sorted(plain.glob("*.boink")):
            other = ("lib/ui/" if file.stem in names else "") + file.name
            for command in ("emit", "explain"):
                run = lambda cwd, f: subprocess.run([boink, command, f], cwd=cwd, capture_output=True, text=True)
                a, b = run(plain, file.name), run(moved, other)
                want = (a.returncode, normal(a.stdout), a.stderr)
                got = (b.returncode, normal(put_back(b.stdout, names)), put_back(b.stderr, names))
                if want != got:
                    failed = True
                    print(f"  FAIL lib_alias {name}: boink {command} {other} differs")
                    for w, g in zip("".join(map(str, want)).split("\n"), "".join(map(str, got)).split("\n")):
                        if w != g:
                            print(f"    want {w}\n    got  {g}")
                            break
    sys.exit(failed)


main()
