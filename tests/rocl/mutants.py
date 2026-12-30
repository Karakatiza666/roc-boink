# Mutants of packages/rocl: each edit must make a test of tests/rocl/main.roc or an expect of the
# package fail.
#   python3 -I tests/rocl/mutants.py [ROC [FILE]]
# FILE: only the mutants of this module, such as Diff.roc.
# Exits 1 when the tests fail with no mutant, or when a mutant survives, does not apply or does not
# compile. A mutant that runs for more than 60 s counts as killed: some of them never end.
import os, re, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

BOINK = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
D, X, L, S = "Doc.roc", "Lex.roc", "Lower.roc", "Scan.roc"
W, G, F, N, P, R, T = "Words.roc", "Diff.roc", "Fmt.roc", "Lint.roc", "Project.roc", "Report.roc", "Tree.roc"
MUTANTS = [
    ("a method line needs no small letter", X, "'.' => is_small(after) or is_digit(after) or", "'.' => is_digit(after) or"),
    ("`android` goes on", X, "and byte(src, i + 2) == 'd' and !is_word(byte(src, i + 3))", "and byte(src, i + 2) == 'd'"),
    ("a method belongs to the path", X, "if byte(src, stop) == '(' {", "if byte(src, stop) == '[' {"),
    ("an escape does not hide a quote", X, "if b == '\\\\' {\n\t\t\t$i = $i + 2\n\t\t} else if b == '\"' and mark", "if b == '\\\\' {\n\t\t\t$i = $i + 1\n\t\t} else if b == '\"' and mark"),
    ("an open text keeps the brackets behind it", X, "at = before_closers(src, from, end)", "at = end"),
    ("a wrong bracket closes nothing around it", X, "open: open.take_first($n - 1)", "open: open.take_first($n)"),
    ("a hole does not go on as text", X, "if (mark == '\"' or mark == '\\\\') Text(mark) else Code", "if (mark == '\"') Text(mark) else Code"),
    ("CR belongs to the line", X, "if ($i > start and byte(src, $i - 1) == '\\r') $i - 1 else $i", "$i"),
    ("a line in a bracket needs no indentation", S, "wide > first_width or (is_closer and wide == first_width)", "wide >= first_width"),
    ("a closing bracket must be deeper", S, "wide > first_width or (is_closer and wide == first_width)", "wide > first_width"),
    ("a continuation needs no indentation", S, "wide > first_width and (goes_on", "wide >= first_width and (goes_on"),
    ("a type does not go on", S, "(is_typing and type_goes_on(src, $tokens, next.head))", "(is_typing and !is_typing)"),
    ("a broken item takes what it owns", S, "starts and !is_op(src, token(tokens, $last), ',') and (is_first or !follows_comma)", "starts and !starts"),
    ("a broken list gives items", S, "starts and !is_op(src, token(tokens, $last), ',') and (is_first or !follows_comma)", "starts"),
    ("the errors behind the cut stay", S, "whole.faults.keep_if(|f| f.at < m.at)", "whole.faults"),
    ("a comment in an item has no row", S, "$rows = $rows.append({ at: $head, end: stop.end, tabs: from_tabs, extra })", "$rows = $rows"),
    ("an `if` with `else` owns", S, "If => if (find(tokens, 1, |t| is_else(src, t)).is_ok()) item(src, tokens, base, 0) else", "If => if (tokens.is_empty()) item(src, tokens, base, 0) else"),
    ("each name needs no brackets", S, "!is_op(src, t, '.') and !is_op(src, t, '?')", "!is_op(src, t, '.') and !is_op(src, t, '?') and t.len > 2"),
    ("a second error of a line shows", S, "if (p.faults.is_empty()) { ..p, faults: [{ at: t.at, len: t.len, title, text: sentence }] } else p", "{ ..p, faults: p.faults.append({ at: t.at, len: t.len, title, text: sentence }) }"),
    ("braces of a record count", S, "if !has_match and ends_expression(token(tokens, i - 1))", "if !has_match"),
    ("braces of a match count", S, "if !has_match and ends_expression(token(tokens, i - 1))", "if ends_expression(token(tokens, i - 1))"),
    ("the names of the file do not count", S, "$most = max($most, bars(src, start + 1, t.at + t.len))", "$most = 0"),
    ("an edit reads only the piece it is in", D, "i.at + i.piece.seen >= at", "i.at + i.piece.size >= at"),
    ("an edit keeps old pieces too early", D, "if $at >= ends.new_end {", "if $at + 9 >= ends.new_end {"),
    ("the first line sets the unit", D, ">= ($steps.get($best) ?? 0) and", "> 0 and $best == 0 and"),
    ("a wrong depth shows at each line", D, "width > owner.width + step and before == NoSibling", "width > owner.width + step"),
    ("a half level is good", D, "width % step != 0", "width % step > step"),
    ("a wrong owner shows at each line", D, "fault: if (before == NoSibling) fault(\"OWNER WITHOUT ITEMS\", owner_text(o.kind)) else Err(NoFault)", "fault: fault(\"OWNER WITHOUT ITEMS\", owner_text(o.kind))"),
    ("an `else` needs no `if`", D, "if is_else and !has_if {", "if is_else and !is_else {"),
    ("an `else` stays without its `if`", D, "o.is_left_out or (is_else and after_left_out)", "o.is_left_out"),
    ("the last item of a name counts", D, "names.get(p.name) != Ok(index)", "names.get(p.name).is_err()"),
    ("a name of a loop counts everywhere", D, "if is_in_loop(doc.items, item.loop, loop) {", "if is_in_loop(doc.items, item.loop, loop) or loop != Once {"),
    ("an owner with an error keeps its items", D, "is_left_out = item.is_left_out or owner", "is_left_out = item.is_left_out"),
    ("the end of an item is one too far", D, "$nexts.set($open.last() ?? 0, $i)", "$nexts.set($open.last() ?? 0, $i + 1)"),
    ("two paths can have one name", D, "if (lens_names.get(name) ?? r.path) == r.path {", "if (lens_names.get(name) ?? r.path) == r.path or has_state {"),
    ("an inner loop starts at 0", L, "if item.loop == Once {", "if item.loop == item.loop {"),
    ("a loop always counts", L, "Loop(l) if item.piece.kind == Item and item.piece.name != \"\" and !item.is_left_out => {", "Loop(l) if item.piece.kind == Item => {"),
    ("`named` behind a method line stays there", L, "if (p.chain) value.append(Line(tabs + 1)) else value", "value"),
    ("a chain closes at each `else`", L, "if (goes_on) inside else inside.append(Line(tabs)).append(Text(\"}\"))", "inside.append(Line(tabs)).append(Text(\"}\"))"),
    ("rows lose their indentation", L, "Line(tabs + row.tabs + row.extra // unit)", "Line(tabs + row.tabs)"),
    ("the type of a broken definition stays", L, "Annotation => !(after.is_left_out", "Annotation => (item.is_left_out or !item.is_left_out) or !(after.is_left_out"),
    ("the import of `Ref` comes twice", L, "if has_names and !has_ref_import {", "if has_names {"),
    ("`Ref` of another module is good", L, "needs_ref and name == w.ref and path != options.ref", "needs_ref and name == w.ref and path == \"\""),
    ("a run is one column off", L, "col: r.src_col + (at.col - r.out_col)", "col: r.src_col + (at.col - r.out_col) + 1"),
    ("the last lens field is lost", L, "\" }\", depth", "\" }\", 1"),
    ("a comma at the end is a word", W, "if !(is_comma and is_last) {", "if !(is_comma and is_last and tokens.is_empty()) {"),
    ("a comment is a word", W, "item.at + item.piece.end).keep_if(|t| t.kind != Comment)", "item.at + item.piece.end)"),
    ("a short text ends in a character", W, ">= 0x80 and (bytes.get($end) ?? 0) < 0xC0 {", ">= 0xFF and (bytes.get($end) ?? 0) < 0xC0 {"),
    ("JSON keeps a quote", W, "'\"' => out.concat(['\\\\', '\"'])", "'\"' => out.append('\"')"),
    ("the owner of a row is one row off", T, "Owner(o) => items.get(o)", "Owner(o) => items.get(o + 1)"),
    ("a new owner is no move", G, "(Owner(a), Owner(b)) => new_of.get(a) != Ok(Match(b))", "(Owner(a), Owner(b)) => new_of.get(a) != Ok(Match(b)) and False"),
    ("an item at column 0 did not move", G, "\t\t_ => True\n\t}\n\ntop_label", "\t\t_ => False\n\t}\n\ntop_label"),
    ("a name does not join", G, "repeat_steps(a, b, by_name(a, b, none))", "repeat_steps(a, b, none)"),
    ("the owner does not count for equal code", G, "OwnedBy(o) if where_ == SameOwner => \"${o.to_str()} ${r.key}\"", "OwnedBy(_) if where_ == SameOwner => r.key"),
    ("each new item is a changed one", G, "if (where_ == SameOwner) 50 else 70", "if (where_ == SameOwner) 1 else 1"),
    ("a changed item of another owner is new", G, "if (where_ == SameOwner) 50 else 70", "if (where_ == SameOwner) 50 else 101"),
    ("the order does not count", G, "if is_rising(olds) {", "if is_rising(olds) or !olds.is_empty() {"),
    ("each item below a new one is listed", G, "and !is_owned_by_alone(r)).map(", "and (is_owned_by_alone(r) or !is_owned_by_alone(r))).map("),
    ("the difference takes the whole end", G, "while $end < most and old.get(", "while $end < 0 and old.get("),
    ("the layout is not checked", F, "if (is_safe) Ok(text) else Err(Unsafe)", "if (is_safe or !is_safe) Ok(text.drop_suffix(\"\\n\")) else Err(Unsafe)"),
    ("comments go to the depth of the item", F, "max(depth, min(level, most))", "depth"),
    ("a comment keeps any depth", F, "max(depth, min(level, most))", "level"),
    ("blank lines stay", F, "$out = if (is_second) $out else $out.append(\"\")", "$out = $out.append(\"\")"),
    ("a method line gets no second level", F, "(if (row.tabs > 0) row.tabs + 1 else 0)", "row.tabs"),
    ("`roc fmt` lines of a chain are not deeper", F, "if ($is_chain and text != \"\") \"\\t${text}\" else text", "text"),
    ("a reference does not come back", F, "t.replace_first(stand_in(i), \"&${Str.join_with(r.path, \".\")}\")", "t.replace_first(stand_in(i), Str.join_with(r.path, \".\"))"),
    ("`at` before `turn` is a warning", N, "calls.drop_first(n).any(|c| c.name == \"at\")", "calls.any(|c| c.name == \"at\")"),
    ("a prefab of a prefab has no place", N, "while $prefabs.len() != $before {", "while $prefabs.len() != $before and $before == 1 {"),
    ("a group has a place", N, "(placed and call.name != \"copies\")", "placed"),
    ("the comment does not help", N, "above = line_start(src, start.minus_saturated(1))", "above = start"),
    ("prefabs of other files do not count", N, "s.insert(\"${o.module}.${name}\", {})", "s.insert(name, {})"),
    ("the platform is a package", P, "[_, \":\", \"platform\", _, .. as rest] => entries(rest, found)", "[_, \":\", \"platform\", at, .. as rest] => entries(rest, found.append({ name: \"pf\", at }))"),
    ("a URL gets the folder", P, "d.at.contains(\":/\")", "d.at.contains(\":///\")"),
    ("an odd digit is good", P, "digits.len() % 2 == 0", "digits.len() % 2 < 2"),
    ("a crash stays at the constant", R, "is_at_named_line: True", "is_at_named_line: False"),
    ("a crash shows twice", R, "p.is_at_named_line or !crashes.contains(p.message)", "p.is_at_named_line or !crashes.contains(p.message) or p.message != \"\""),
    ("a result of a cause stays", R, "!(p.is_unresolved and has_cause)", "!(p.is_unresolved and has_cause and False)"),
    ("the made line stays", R, "Ok(i) if quoted != \"\" =>", "Ok(i) if quoted == \"\" =>"),
    ("the bare name has no hint", R, "Write `&${name}`.", "Write `${name}`."),
    ("a warning of a package shows", R, "\t\t\t} else {\n\t\t\t\tErr(NotOurs)\n\t\t\t}", "\t\t\t} else {\n\t\t\t\tOk({ problem: { file: r.file, line: r.line, col: r.col, len: 1, severity, title: r.title, text: \"\" }, is_at_named_line: False, is_unresolved: False, message })\n\t\t\t}"),
]


def test(roc, root):
    out = ""
    for package in ("packages/rocl/main.roc", "tests/rocl/main.roc"):
        try:
            done = subprocess.run([roc, "test", "--no-cache", "-j1", package], cwd=root, capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            return "FAILED"
        out = done.stdout + done.stderr
        # A failed test can quote a report, but not at the start of a line.
        if re.search(r"^── ✗ (?!fail|crash)|[1-9]\d* compiler error", out, re.M):
            return "DOES NOT COMPILE\n" + out[-1500:]
        if not re.search(r"All \(\d+\) tests passed", out):
            return "FAILED"
    return "PASSED"


def run(roc, mutant):
    name, file, old, new = mutant
    with tempfile.TemporaryDirectory() as root:
        copy(root)
        path = os.path.join(root, "packages/rocl", file)
        with open(path, encoding="utf-8") as f:
            text = f.read()
        if text.count(old) != 1:
            return name, f"NOT APPLIED, the text is there {text.count(old)} times"
        with open(path, "w", encoding="utf-8") as f:
            f.write(text.replace(old, new))
        return name, test(roc, root)


def copy(root):
    for folder in ("packages/rocl", "tests/rocl"):
        shutil.copytree(os.path.join(BOINK, folder), os.path.join(root, folder), ignore=shutil.ignore_patterns("yard"))


def main():
    roc = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(BOINK, "tools/roc/roc"))
    with tempfile.TemporaryDirectory() as root:
        copy(root)
        found = test(roc, root)
        if found != "PASSED":
            sys.exit("rocl mutants: the tests fail with no mutant: " + found)
    only = sys.argv[2] if len(sys.argv) > 2 else ""
    mutants = [m for m in MUTANTS if only in m[1]]
    bad = 0
    with ThreadPoolExecutor(3) as pool:
        for name, found in pool.map(lambda m: run(roc, m), mutants):
            if found != "FAILED":
                bad += 1
                print(f"{name}: {'SURVIVED' if found == 'PASSED' else found}", flush=True)
    print(f"rocl mutants: {len(mutants) - bad} of {len(mutants)} killed")
    sys.exit(1 if bad else 0)


main()
