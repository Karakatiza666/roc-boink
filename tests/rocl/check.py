#!/usr/bin/env python3
# The reader of `.rocl` files (packages/rocl) on the examples of the author document.
#   python3 -I tests/rocl/check.py ROC
# Each block NAME.rocl of docs/design/rocconstein-author-design.md must give the block NAME.roc,
# byte for byte, and pass `compare` of tests/author_doc/check.py.
import os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
BOINK = os.path.dirname(os.path.dirname(HERE))


def author_doc():
    # The functions of tests/author_doc/check.py, whose last line runs it.
    path = os.path.join(BOINK, "tests/author_doc/check.py")
    with open(path, encoding="utf-8") as f:
        text = f.read()
    assert text.endswith("\nmain()\n"), path
    found = {"__file__": path}
    exec(compile(text[: -len("main()\n")], path, "exec"), found)
    return found


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: check.py ROC")
    doc = author_doc()
    blocks = {info: text for _, info, text in doc["blocks"](doc["read"](doc["DOC"])) if info}
    examples = [name[:-5] for name in blocks if name.endswith(".rocl")]
    bad = [] if len(examples) >= 4 else ["the document has fewer than 4 .rocl examples"]
    with tempfile.TemporaryDirectory() as folder:
        tool = os.path.join(folder, "tool")
        built = subprocess.run([sys.argv[1], "build", "--opt=speed", os.path.join(HERE, "tool.roc"), "--output=" + tool], capture_output=True, text=True)
        if not os.path.exists(tool):
            sys.exit(built.stdout + built.stderr)
        for name in examples:
            rocl, roc = blocks[name + ".rocl"], blocks[name + ".roc"]
            made = subprocess.run([tool, "lower", name, rocl], capture_output=True, text=True).stdout
            errors = subprocess.run([tool, "errors", name, rocl], capture_output=True, text=True).stdout
            if errors:
                bad.append(f"{name}: {errors}")
            bad += doc["compare"](name, rocl, made)
            if made != roc:
                pairs = zip(made.split("\n") + [None], roc.split("\n") + [None])
                line, (a, b) = next((i, p) for i, p in enumerate(pairs, 1) if p[0] != p[1])
                bad.append(f"{name}.roc:{line}: the reader gives\n{a}\nand the document has\n{b}")
    print("\n".join(bad) if bad else f"rocl: {len(examples)} examples of the author document give its Roc")
    sys.exit(1 if bad else 0)


main()
