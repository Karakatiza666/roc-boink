#!/usr/bin/env python3
"""Two code shapes that `--opt=speed` of the pinned compiler gets wrong and that `roc test` does not show.

1. A parameter of a `:=` or `::` type that its definition does not use: the build can crash on
   it (roc-lang/roc#14731). Add a field that uses it, such as `of : [Any, One(a)]`.
2. In a `while` loop, a name that holds `$x` or a field of it while a call makes the next `$x`: a
   list under the name can change too, with no message. Take what you need before the call
   (`old = $x.list.get(0)`), or go through the turns with `for`.

Usage: roc-hazards.py [PATH ..] | --self-test. Without a path, the .roc files and the scripts
of the .boink files that git lists here, but for those in SKIPPED. Exit 1 if there is a finding,
or, without a path, if a type in HOST_HANDLES or EXCEPTIONS is not found.
"""
import os
import re
import subprocess
import sys

# Programs that are not built by CI, and a program that reproduces a compiler fault.
SKIPPED = ("experiments/", "tests/dvui/compiler-repros/")

# A handle that a hosted function takes to fix a type variable of its result, such as
# `Child(a) := [Child(U64)]`. The compiler refuses a hosted result with a type variable that no
# argument names, and a field that uses the parameter would change the host's ABI, in the hosts
# of each platform. These types stay as they are.
HOST_HANDLES = {
    ("platforms/android/Host.roc", "Model"), ("platforms/android/Host.roc", "Child"),
    ("platforms/blitz/Host.roc", "Model"), ("platforms/blitz/Host.roc", "Child"),
    ("platforms/dvui/Host.roc", "Model"), ("platforms/dvui/Host.roc", "Child"),
    ("platforms/ios/Host.roc", "Model"), ("platforms/ios/Host.roc", "Child"),
    ("platforms/macos/Host.roc", "Model"), ("platforms/macos/Host.roc", "Child"),
    ("platforms/spec/Host.roc", "Slot"),
    ("platforms/web/Host.roc", "Child"), ("platforms/web/Host.roc", "Mode"),
    ("tests/blitz/fiberpf/pf/Host.roc", "Child"),
    ("tests/dvui/fiberpf/pf/Host.roc", "Child"),
    ("tests/mandelbrot/platform/Host.roc", "Slot"),
}

# Types that stay as they are for roc-lang/roc#14731: the repro of the issue crashes Roc 12-16 (5 of 5
# builds) and not the pinned 12-28 (45 of 45). tests/dvui/compiler-repros/22-unused-type-param builds
# both types in the shape of the issue, each at two parameters, with --opt=speed. The ci step
# roc-repros runs it, so it shows a later pin that crashes again.
EXCEPTIONS = {
    ("packages/core/Js.roc", "Handle"),  # the parameter names the kind of the JS object, the JSON form has the id only
    ("packages/devmode/DevMode.roc", "Part"),  # a release build keeps no value, so the record has no size for it
}

TOKEN = re.compile(
    r"""(?P<nl>\n)|(?P<space>[ \t\r]+)|(?P<comment>\#[^\n]*)|(?P<line_str>\\\\)|(?P<str>")
    |(?P<char>'(?:\\u\([0-9a-fA-F]+\)|\\.|[^'\\\n])')
    |(?P<name>\$?[A-Za-z0-9_]+!?)
    |(?P<op>\|\||=>|->|==|!=|<=|>=|\?\?|\.\.\.|\.\.|::|:=|[^\w\s])""",
    re.X,
)

# After one of these a `|` ends a pattern, after anything else it starts the parameters.
CLOSERS = {")", "]", "}"}
KEYWORDS = {"return", "else", "if", "match", "and", "or", "in", "expect", "dbg", "crash"}
CONTINUES = {".", "->", "??", "+", "-", "*", "/", "==", "!=", "<=", ">=", "<", ">", "and", "or",
             "else", "?", "&", "|"}


def lex(text, pos=0, line=1, out=None, in_braces=False):
    """Appends (token, line, column) to `out`; the code inside `${..}` of a string is lexed too."""
    out = [] if out is None else out
    depth = 0
    while pos < len(text):
        m = TOKEN.match(text, pos)
        if m is None:
            pos += 1
            continue
        kind, tok, start = m.lastgroup, m.group(), pos
        pos = m.end()
        if kind == "nl":
            line += 1
        elif kind in ("str", "line_str"):
            end = '"' if kind == "str" else "\n"
            while pos < len(text) and text[pos] != end:
                if text[pos] == "\\" and kind == "str":
                    pos += 2
                elif text.startswith("${", pos):
                    out.append(("(", line, pos - text.rfind("\n", 0, pos)))
                    pos, line = lex(text, pos + 2, line, out, True)
                    out.append((")", line, 0))
                else:
                    pos += 1
            if kind == "str":
                pos += 1
            out.append(('""', line, start - text.rfind("\n", 0, start)))
        elif kind in ("name", "op", "char"):
            if tok == "{":
                depth += 1
            elif tok == "}":
                if in_braces and depth == 0:
                    return pos, line
                depth -= 1
            out.append((tok, line, start - text.rfind("\n", 0, start)))
    return (pos, line) if in_braces else out


def params_end(toks, i):
    """The index of the `|` that closes the parameters opened at `i`, or None for a pattern."""
    depth = 0
    for j in range(i + 1, len(toks)):
        t = toks[j][0]
        if t in "([{":
            depth += 1
        elif t in CLOSERS:
            depth -= 1
            if depth < 0:
                return None
        elif depth == 0 and t == "|":
            return j
        elif depth == 0 and t in ("=>", "="):
            return None
    return None


def lambdas(toks):
    """(first, last) token of each function."""
    first_of_line = {}
    for i, (_, line, _col) in enumerate(toks):
        first_of_line.setdefault(line, i)
    found = []
    for i, (t, line, _) in enumerate(toks):
        if t not in ("|", "||"):
            continue
        prev = toks[i - 1][0] if i else "="
        starts_line = first_of_line[line] == i
        value_before = prev in CLOSERS or prev == '""' or (
            re.match(r"[$\w'\"]", prev) and prev not in KEYWORDS)
        if value_before and not starts_line:
            continue
        close = i if t == "||" else params_end(toks, i)
        if close is None or close + 1 >= len(toks):
            continue
        after = toks[close + 1][0]
        # `| A | B =>`: a match branch, not a function.
        if t == "|" and after == "=>":
            continue
        indent = toks[first_of_line[line]][2]
        depth = 0
        j = close + 1
        while j < len(toks):
            u, l, col = toks[j]
            if u in ("(", "[", "{"):
                depth += 1
            elif u in CLOSERS:
                depth -= 1
                if depth < 0:
                    break
            elif depth == 0:
                if u == "," or u == "=>":
                    break
                new_line = first_of_line[l] == j and j > close + 1
                if new_line and col <= indent and u not in CONTINUES:
                    break
            j += 1
        found.append((i, j - 1))
    return found


def declarations(toks):
    """(name, parameters, operator, body, line) of each type declaration with parameters."""
    first_of_line = {}
    for i, (_, line, _col) in enumerate(toks):
        first_of_line.setdefault(line, i)
    for i, (name, line, _) in enumerate(toks):
        if first_of_line[line] != i or not name[0].isupper() or i + 1 >= len(toks) or toks[i + 1][0] != "(":
            continue
        params, j = [], i + 2
        while j + 1 < len(toks) and re.match(r"_?[a-z]\w*$", toks[j][0]):
            params.append(toks[j][0])
            j += 2 if toks[j + 1][0] == "," else 1
        if not params or j + 1 >= len(toks) or toks[j][0] != ")" or toks[j + 1][0] not in (":=", "::", ":"):
            continue
        body, depth, k = [], 0, j + 2
        while k < len(toks):
            t, l, col = toks[k]
            if depth == 0 and first_of_line[l] == k and col <= toks[i][2] and t not in CLOSERS:
                break
            if depth == 0 and t == "." and k + 1 < len(toks) and toks[k + 1][0] == "{":
                break
            depth += (t in ("(", "[", "{")) - (t in CLOSERS)
            body.append(t)
            k += 1
        yield name, params, toks[j + 1][0], body, line


def occurrences(body, params):
    """For each use of a parameter: its index and the type arguments around it, outer first."""
    stack = []
    for i, t in enumerate(body):
        if t in ("(", "[", "{"):
            name = body[i - 1] if t == "(" and i else ""
            module = body[i - 3] if i > 2 and body[i - 2] == "." else ""
            # In `[..]` an uppercase name is a tag, not a type.
            applies = name[:1].isupper() and not (stack and stack[-1][0] == "[")
            stack.append([t, (module, name) if applies else None, 0])
        elif t in CLOSERS and stack:
            stack.pop()
        elif t == "," and stack:
            stack[-1][2] += 1
        elif t in params and body[i + 1:i + 2] != [":"]:
            yield params.index(t), [(f[1], f[2]) for f in stack if f[1]]


def unused_parameters(files):
    """(path, line, type, parameter) for each unused parameter of a nominal type.

    `files` is a list of (path, tokens). A parameter that only goes to a parameter that is
    not used is not used either. A type that is not declared here uses all its arguments.
    """
    decls = [(path, *d) for path, toks in files for d in declarations(toks)]
    by_name = {}
    for n, d in enumerate(decls):
        by_name.setdefault(d[1], []).append(n)

    def target(applied, path):
        module, name = applied
        found = by_name.get(name, [])
        if module:
            # A module of another package can have a type of the same name as one here.
            found = [n for n in found if os.path.basename(decls[n][0]) == module + ".roc"]
        near = [n for n in found if os.path.dirname(decls[n][0]) == os.path.dirname(path)]
        found = near or found
        return found[0] if len(found) == 1 else None

    uses = [list(occurrences(body, params)) for _, _, params, _, body, _ in decls]
    used = set()
    while True:
        before = len(used)
        for n, d in enumerate(decls):
            for p, around in uses[n]:
                if all(target(name, d[0]) is None or (target(name, d[0]), arg) in used
                       for name, arg in around):
                    used.add((n, p))
        if len(used) == before:
            break
    return [(path, line, name, param)
            for n, (path, name, params, op, _, line) in enumerate(decls) if op != ":"
            for p, param in enumerate(params) if (n, p) not in used]


# Methods of numbers, which hold no list.
OF_NUMBERS = re.compile(r"(plus|minus|times|div|rem|mod|bitwise|shl|shr|abs|min|max|to_[iuf]\d+)(_|$)")


def while_bodies(toks):
    """(first, end) of the tokens in the braces of each `while`."""
    for i, (t, _, _) in enumerate(toks):
        depth, start = 0, None
        for j in range(i + 1, len(toks)) if t == "while" else ():
            u = toks[j][0]
            # The body opens a new line. A record in the condition does not.
            if u == "{" and depth == 0 and start is None and j + 1 < len(toks) and toks[j + 1][1] > toks[j][1]:
                start = j + 1
            depth += (u in ("(", "[", "{")) - (u in CLOSERS)
            if depth == 0 and start is not None:
                yield start, j
                break


def path_at(toks, i):
    """The variable at `i` with the fields after it, as a tuple, and the index after them. A method is no field."""
    path, j = (toks[i][0],), i + 1
    while j + 1 < len(toks) and toks[j][0] == "." and re.match(r"[a-z_]\w*$|\d+$", toks[j + 1][0]):
        if j + 2 < len(toks) and toks[j + 2][0] == "(":
            break
        path += (toks[j + 1][0],)
        j += 2
    return path, j


def kept_paths(toks, i, end):
    """The `$x` and `$x.field` that an expression keeps: itself, or in a record, a tuple, a tag or a list."""
    calls = []
    for j in range(i, end):
        t, before = toks[j][0], toks[j - 1][0]
        if t in ("(", "[", "{"):
            calls.append(t == "(" and (before in (")", "!") or re.match(r"[a-z_$]", before) is not None))
        elif t in CLOSERS and calls:
            calls.pop()
        elif t[0] == "$" and not any(calls):
            path, after = path_at(toks, j)
            if (before in ("=", "(", "[", "{", ",", ":", "..")
                    and (after == end or toks[after][0] in CLOSERS or toks[after][0] == ",")):
                yield path


def held_lists(toks):
    """(line, name, line of the call) for each name of the second shape."""
    for start, end in while_bodies(toks):
        for i in range(start, end - 1):
            name, line, col = toks[i]
            if not re.match(r"[a-z]\w*$", name) or toks[i + 1][0] != "=" or toks[i - 1][1] == line:
                continue
            # The binding goes on in lines that are further in, or that close a bracket.
            stop = next((j for j in range(i + 2, end) if toks[j][1] > toks[j - 1][1] and toks[j][2] <= col
                         and toks[j][0] not in CLOSERS), end)
            for path in kept_paths(toks, i + 2, stop):
                change = next((j for j in range(stop, end) if toks[j][0] == path[0] and toks[j - 1][1] < toks[j][1]
                               and toks[j + 1][0] == "=" and gives_away(toks, j + 2, end, path)), None)
                uses = [j for j in range(stop, end) if toks[j][0] == name]
                if change and any(j > change and is_whole(toks, j) for j in uses) and not any(is_number(toks, j) for j in uses):
                    yield line, name, toks[change][1]
                    break


def gives_away(toks, i, end, path):
    """Whether the expression at `i` calls something with the value at `path`, or with one that holds it."""
    line = toks[i][1]
    indent = min(col for _, l, col in toks[i - 2:i + 1] if l == toks[i - 2][1])
    depth = 0
    for j in range(i, end):
        t, l, col = toks[j]
        if l > line and col <= indent and t not in CLOSERS:
            return False
        if t == path[0]:
            given, after = path_at(toks, j)
            is_method = toks[after][0] == "." and not OF_NUMBERS.match(toks[after + 1][0])
            if path[:len(given)] == given and (is_method or (depth > 0 and toks[j - 1][0] in ("(", ","))):
                return True
        depth += (t == "(") - (t == ")")
    return False


def is_whole(toks, i):
    """Whether a name is read as a value, and not in a sum or a test."""
    before, after = toks[i - 1][0], toks[i + 1][0] if i + 1 < len(toks) else ""
    return after == "." or (before in ("(", ",", "[", "=", ":", "match", "in") and (after in CLOSERS or after in (",", "{")))


def is_number(toks, i):
    """Whether a name stands in a sum or beside a `<`."""
    signs = ("+", "-", "*", "/", "%", "<", ">", "<=", ">=")
    return toks[i - 1][0] in signs or toks[i + 1][0] in signs


def self_test():
    types = [
        ("Phantom(a) :: { n : U64 }\n", 1),
        ("Buffer(a) := { n : U64 }.{\n\tnone : Buffer(a)\n}\n", 1),
        ("A(a) :: { n : U64 }\nM(a) :: {\n\ton : U64,\n\tlater : A(a),\n}\n", 2),
        ("A(a, b) :: [X(b), Y]\n", 1),
        ("A(a) :: { of : [Any, One(a)] }\nM(a) :: { later : A(a), l : List(a) }\n", 0),
        ("P(w) := [One(w -> U64), Two]\nT(a) := [Leaf, Node(T(a), a)]\n", 0),
        ("Alias(a) : { n : U64 }\n", 0),
    ]
    loop = "f = |n| {\n\tvar $b = new(n)\n\twhile $b.n < 3 {\n\t\t%s\n\t\t%s\n\t\t%s\n\t}\n}\n"
    take, call, read = "old = $b.marks", "$b = $b.bump()", "show!(old)"
    held = [
        (loop % (take, call, read), 1),
        (loop % ("old = $b", call, "show!(old.marks)"), 1),
        (loop % ("old = { l: $b.marks, n }", call, "show!(old.l)"), 1),
        (loop % ("old = [$b.marks]", call, "all = List.len(old)"), 1),
        (loop % ("old = Some(\n\t\t\t$b.marks,\n\t\t)", call, read), 1),
        (loop % ("old = Some($b.marks)", call, "match old {\n\t\t\tSome(l) => show!(l)\n\t\t}"), 1),
        (loop % (take, "$b = bump($b, 1)", read), 1),
        (loop % (take, "if n > 1 {\n\t\t\t$b = $b.bump()\n\t\t}", read), 1),
        (loop % (take, "$b = { ..$b, marks: $b.marks.set(0, 1) ?? [] }", read), 1),
        # Read before the call, a number, another field, a copy, and a loop that is right.
        (loop % (take, read, call), 0),
        (loop % ("old = $b.marks.get(0) ?? 0", call, read), 0),
        (loop % ("old = $b.n", call, "if old + 1 == $b.n {}"), 0),
        (loop % ("old = $b.n", call, "if old % 2 == 0 {\n\t\t\tshow!(old)\n\t\t}"), 0),
        (loop % ("old = $b", "$b = $b.plus_wrap(1)", read), 0),
        (loop % ("old = $b.next", "$b = { ..$b, late: $b.late.turn(1) }", read), 0),
        (loop % ("old = $b.marks.map(|x| x)", call, read), 0),
        ((loop % (take, call, read)).replace("while $b.n < 3", "for _ in turns"), 0),
    ]
    types += held
    found = lambda s: len(unused_parameters([("m.roc", lex(s))])) + len(list(held_lists(lex(s))))
    wrong = [s for s, n in types if found(s) != n]
    # `Game.State` of another package is not the `State` here, which uses no parameter.
    other = lex("State(s) : { n : U64 }\nKit(e) := { state : Game.State(e) }\n")
    local = lex("State(s) : { n : U64 }\nKit(e) := { state : State(e) }\n")
    if unused_parameters([("a/Native.roc", other)]) or not unused_parameters([("a/Native.roc", local)]):
        wrong.append("a qualified type of another module")
    for s in wrong:
        print("self-test failed:\n" + s)
    print(f"self-test: {len(types) + 1 - len(wrong)} of {len(types) + 1} right")
    return 1 if wrong else 0


def main(args):
    if args == ["--self-test"]:
        return self_test()
    handles = set() if args else HOST_HANDLES | EXCEPTIONS
    if not args:
        listed = subprocess.run(
            ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "*.roc", "*.boink"],
            check=True, capture_output=True, text=True).stdout
        args = [p for p in listed.split("\0") if p and not p.startswith(SKIPPED)]
    count = 0
    files = []
    for path in args:
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                text = f.read()
        except (FileNotFoundError, IsADirectoryError):
            continue
        if path.endswith(".boink"):
            # Only the script blocks are Roc; blank the rest so line numbers stay.
            keep = [m.span(1) for m in re.finditer(r"^<script[^>]*>(.*?)^</script>", text, re.M | re.S)]
            text = "".join(c if c == "\n" or any(a <= i < b for a, b in keep) else " "
                           for i, c in enumerate(text))
        files.append((path, lex(text)))
    for path, line, name, param in unused_parameters(files):
        if (path, name) in HOST_HANDLES | EXCEPTIONS:
            handles.discard((path, name))
            continue
        print(f"{path}:{line}: the type {name} does not use its parameter {param}")
        count += 1
    for path, toks in files:
        for line, name, change in held_lists(toks):
            print(f"{path}:{line}: `{name}` still holds a list that the call in line {change} can change")
            count += 1
    for path, name in sorted(handles):
        print(f"{path}: HOST_HANDLES or EXCEPTIONS has the type {name}, which is not an unused parameter here")
        count += 1
    print(f"roc-hazards: {count} findings in {len(args)} files")
    return 1 if count else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
