"""Checks the answers of one job: check.py uikit|swiftui|mutants <verdicts.tsv>.

uikit:   the chosen form. Each answer must be "yes".
swiftui: a record of the form that was not chosen. Each "no" is printed, none is an error.
mutants: each answer that a mutant aims at must be "no", in both forms. Else the test proves nothing.
"""
import sys

part, path = sys.argv[1:]
KILLED = {
    "mutants1": ["P1.edge.cancel", "P3.edge", "P3.content", "M.heldBelow", "P7.push", "P7.pop"],
    "mutants2": ["P4.back", "P4.code", "P4.pop2", "P5.state", "P5.scroll"],
}
MUST = """P1.edge.cancel P1.edge.complete P2.refuse.edge P2.refuse.edge.keeps P2.refuse.back P3.edge P3.content P3.button
P3.free P3.late P3.late.keeps P3.late.next P4.edge.cancel P4.edge.complete P4.back P4.code P4.pop2 P5.state P5.scroll
P6.push.complete P6.push.cancel P6.pop.complete P6.pop.cancel P6.repl.complete P6.pushAfterSet P6.pushDuringPop
P6.popDuringPush P6.pushDuringPush P7.push P7.replace P7.pop M.pop3 M.heldBelow Z.cancel Z.held.edge Z.held.content
Z.held.down""".split()

rows = [line.rstrip("\n").split("\t") for line in open(path, encoding="utf-8")]
answers = {(arm, run, name): answer for _, arm, run, name, answer, _ in rows if answer != "note"}
errors = []
if part == "mutants":
    for run, names in KILLED.items():
        for arm in ("swiftui", "uikit"):
            for name in names:
                got = answers.get((arm, run, name), "missing")
                if got != "no":
                    errors.append(f"not killed: {run} {arm} {name}: {got}")
else:
    for name in MUST:
        got = answers.get((part, "main", name), "missing")
        if got != "yes":
            errors.append(f"{part} {name}: {got}")
print(*errors or ["all answers as expected"], sep="\n")
sys.exit(bool(errors) and part != "swiftui")
