# XS1d: writes tests/parity/specs/misplaced.scm and misplaced_tpl.scm (the same steps on the
# plain Roc app and the template app). Run from the repository root:
#   python3 tests/parity/misplaced/gen_specs.py
import sys
MOVED = {"a": "S", "b1": "XSc", "b2": "XSc", "d": "S", "e": "S", "g": "S", "h": "S", "j": "S", "k": "XiS"}
NAMES = {"a": "span in table", "b1": "text and a hole in table", "b2": "text and a hole in tr",
         "d": "tr outside a table", "e": "td outside a table", "g": "p in p", "h": "a in a",
         "j": "div in p", "k": "text in table, siblings after it (a mis-bind today, not an abort)"}
PLACES = ["plain", "each", "if", "await", "fn"]

def texts(n):
    s, c = "S" + "?" * n, "C" + "!" * n
    out = []
    for p in PLACES:
        after = s if p == "each" else c
        yield p, s, after

def spec(title, app, note):
    L = [f"; {note}", f'(test "{title}"', "  (setup", f'    (app "{app}")', "    (seed 1)", "    (hosts web blitz))", "  (steps"]
    n = 0
    keys = list(MOVED)
    for i, k in enumerate(keys):
        L.append(f"    ; case {k}: {NAMES[k]}, in each place")
        L.append(f'    (expect-text (css "#key") "{k}")')
        s, c = "S" + "?" * n, "C" + "!" * n
        L.append(f'    (expect-text (css "#r-pend") "{MOVED[k].replace("S", s)}{c}")')
        L.append("    (advance 50)")
        L.append('    (expect-count (css "#r-pend") 0)')
        for p, s, after in texts(n):
            L.append(f'    (expect-text (css "#r-{p}") "{MOVED[k].replace("S", s)}{after}")')
        if k == "a":
            L.append("    ; The span is in the DOM, but Blitz's table layout gives no box to a table child")
            L.append("    ; that is not a table part (no CSS anonymous table objects, row DF8): #go, not")
            L.append("    ; #t-plain.")
            L.append('    (click (css "#go"))')
        else:
            L.append('    (click (css "#t-plain"))')
        n += 1
        for p, s, after in texts(n):
            L.append(f'    (expect-text (css "#r-{p}") "{MOVED[k].replace("S", s)}{after}")')
        if i + 1 < len(keys):
            L.append('    (click (css "#next"))')
    L[-1] += "))"
    return "\n".join(L) + "\n"

# The web's debug check tells that the HTML parser moves these views (a server render of one
# does not hydrate): one line per place and text. The first difference is in the plain place.
NEST = {"a": ("div", "<table>", "<span>"), "b1": ("div", "<table>", 'text \\"XS%s\\"'), "b2": ("div", "<table>", 'text \\"XS%s\\"'),
        "d": ("div > div", "<tr>", 'text \\"S%s\\"'), "e": ("div > div", "<td>", 'text \\"S%s\\"'), "g": ("div > p", "<p>", "nothing"),
        "h": ("div > a", "<a>", "nothing"), "j": ("div > p", "<div>", "nothing"), "k": ("div > div", "<table>", 'text \\"X\\"')}

def law(title, app, note):
    L = [f"; {note}", f'(test "{title}"', "  (setup", f'    (app "{app}")', "    (hosts web))", "  (steps"]
    seen, keys = set(), list(MOVED)
    def claim(k, n):
        at, has, got = NEST[k]
        line = f"broken promise: html nesting: at div > div > div > {at}, the view has {has}, the HTML parser gives {got.replace('%s', '?' * n)}. A server render of this view does not hydrate as it is: use valid HTML nesting"
        if line not in seen:
            seen.add(line)
            L.append(f'    (expect-promise "{line}")')
        L.append("    (expect-law)")
    for i, k in enumerate(keys):
        L.append(f'    (expect-text (css "#key") "{k}")')
        L.append("    (advance 50)")
        claim(k, i)
        L.append('    (click (css "#go"))')
        claim(k, i + 1)
        if i + 1 < len(keys):
            L.append('    (click (css "#next"))')
    L[-1] += "))"
    return "\n".join(L) + "\n"

note = ("XS1d (docs/BOINK_CONSOLIDATE.md): author markup an HTML parser moves, mounted in each\n"
        "; place (plain, each, if, await pending and settled, %s), holes updated by a click on\n"
        "; the moved node, on the web and Blitz hosts with one verdict. Every host builds a\n"
        "; template's HTML with no parser rules. No `expect-law` step: the web's debug check tells\n"
        "; that such a view does not hydrate, which fails it there (the law itself is read in\n"
        "; %s.scm, web), and the Blitz driver runs with --boink-check, which checks the law after\n"
        "; every step. `(seed 1)`: on Blitz the await's sleep is on the task layer's simulation,\n"
        "; which `advance` moves, as the web's test clock. Written by misplaced/gen_specs.py.")
lawnote = ("XS1d: the render law of %s.scm's app on the web. Each nesting line of the debug check is\n"
           "; claimed by name, then the law must hold, at the mount of each case and after an update.\n"
           "; Written by misplaced/gen_specs.py.")
for name, app, kind, how in [("misplaced", "tests/parity/misplaced/misplaced_web.roc", "plain Roc", "a helper function"),
                             ("misplaced_tpl", "tests/parity/misplaced_tpl/app.roc", "template", "a snippet")]:
    open(f"tests/parity/specs/{name}.scm", "w").write(spec(f"XS1d misplaced markup, {kind}", app, note % (how, name + "_law")))
    open(f"tests/parity/specs/{name}_law.scm", "w").write(law(f"XS1d misplaced markup, the law, {kind}", app, lawnote % name))
