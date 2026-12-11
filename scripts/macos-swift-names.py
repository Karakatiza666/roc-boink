#!/usr/bin/env python3
"""The C names the Swift host calls are visible to it (a check for Linux, where swiftc is not).

Each platforms/macos/host/**/*.swift file that calls a `boink_engine_*` function (or uses a
`BOINK_*` constant of the headers) must `import BoinkEngine` (a `boink_engine_test_*` name:
`import BoinkEngineTest`), and each such name must be declared in the header of that module
(platforms/macos/engine/boink_engine.h, boink_engine_test.h; module.modulemap). Swift imports
per file, so a file without the import does not see a name another file imports.

    python3 -I scripts/macos-swift-names.py [--self-test]
"""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENG = os.path.join(ROOT, "platforms/macos/engine")
HOST = os.path.join(ROOT, "platforms/macos/host")
NAME = re.compile(r"\b(boink_engine_[a-z0-9_]+)\s*\(")


def declared(header):
    text = open(os.path.join(ENG, header)).read()
    return set(re.findall(r"\b(boink_engine_[a-z0-9_]+)\s*\(", text))


def check(files, main, test):
    bad = []
    for path, text in files:
        imports = set(re.findall(r"(?m)^\s*(?:@testable\s+)?import\s+(\w+)", text))
        # Definitions in Swift (`@_cdecl("boink_host_...")`) are not calls of the engine.
        for name in sorted(set(NAME.findall(text))):
            mod = "BoinkEngineTest" if name.startswith("boink_engine_test_") else "BoinkEngine"
            decl = test if mod == "BoinkEngineTest" else main
            if name not in decl:
                bad.append(f"{path}: {name} is not declared in the header of {mod}")
            elif mod not in imports:
                bad.append(f"{path}: calls {name} but does not `import {mod}`")
    return bad


def main_():
    main, test = declared("boink_engine.h"), declared("boink_engine_test.h")
    if sys.argv[1:] == ["--self-test"]:
        ok = [("a.swift", "import BoinkEngine\nboink_engine_ops(&n)\n")]
        no_import = [("b.swift", "import AppKit\nboink_engine_ops(&n)\n")]
        undeclared = [("c.swift", "import BoinkEngine\nboink_engine_nope()\n")]
        assert not check(ok, main, test), "a good file fails"
        assert check(no_import, main, test), "a file without the import passes"
        assert check(undeclared, main, test), "an undeclared name passes"
        print("macos-swift-names: self-test ok")
        return 0
    files = []
    for d, _, names in os.walk(HOST):
        for n in sorted(names):
            if n.endswith(".swift"):
                p = os.path.join(d, n)
                files.append((os.path.relpath(p, ROOT), open(p).read()))
    bad = check(files, main, test)
    for b in bad:
        print("macos-swift-names: " + b)
    if bad:
        return 1
    print(f"macos-swift-names: {len(files)} Swift files: every boink_engine_* call is declared and imported")
    return 0


sys.exit(main_())
