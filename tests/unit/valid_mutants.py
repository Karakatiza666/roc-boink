# Mutants of packages/valid: each edit of the package must make `roc test` fail. Run by the
# test-roc step (zig build test-roc), inside its capped job, so roc runs here directly; alone:
#   scripts/job.sh heavy -- python3 tests/unit/valid_mutants.py
# Exits 1 when a mutant survives or does not apply.
import subprocess, shutil, os, sys

root = os.getcwd()
muts = [
    ("Num: Below code swapped for Above", "packages/valid/Num.roc", 'Err(Below(lo.to_str()))', 'Err(Above(lo.to_str()))'),
    ("Text: min_len TooShort swapped for TooLong", "packages/valid/Text.roc", 'else TooShort(n))', 'else TooLong(n))'),
    ("list path uses the index, not the key", "packages/valid/Schema.roc", 'under_row(key_of(item, n), n.to_str())', 'under_row(n.to_str(), n.to_str())'),
    ("list index hint uses the key", "packages/valid/Schema.roc", 'under_row(key_of(item, n), n.to_str())', 'under_row(key_of(item, n), key_of(item, n))'),
    ("refine drops all but the first issue", "packages/valid/Schema.roc", 'issues => { ..c, out: Err(issues) }', 'issues => { ..c, out: Err(issues.take_first(1)) }'),
    ("refine never fails", "packages/valid/Schema.roc", 'issues => { ..c, out: Err(issues) }', 'issues => c'),
    ("map2 drops the second field issues", "packages/valid/Checked.roc", '(Err(x), Err(y)) => Err(x.concat(y))', '(Err(x), Err(_)) => Err(x)'),
    ("min_items off by one", "packages/valid/Schema.roc", 'if items.len() < n {', 'if items.len() <= n {'),
    ("optional keeps the required hint", "packages/valid/Text.roc", 'hints = c.hints.map(|h| { ..h, required: Bool.False })', 'hints = c.hints'),
    ("Text max_len hint ignored", "packages/valid/Text.roc", 'note: |h| { ..h, max_len: if (h.max_len == 0) n else h.max_len.min(n) },', 'note: |h| h,'),
    ("Date: century leap rule dropped", "packages/valid/Date.roc", 'if ((y % 4 == 0 and y % 100 != 0) or y % 400 == 0) 29 else 28', 'if (y % 4 == 0) 29 else 28'),
    ("Num: Bad entry reported as Required", "packages/valid/Num.roc", 'code: Malformed }]', 'code: Required }]'),
    ("a rule's note never reaches the hint", "packages/valid/Checked.roc", 'hints: c.hints.map(r.note)', 'hints: c.hints'),
    ("accepted lets false through", "packages/valid/Value.roc", 'test: |b| if (b) Ok(b) else Err(Required)', 'test: |b| Ok(b)'),
    ("under: a path joined without the key", "packages/valid/Checked.roc", 'path: join(key, i.path) }', 'path: i.path }'),
    ("url: a text with a space passes", "packages/valid/Text.roc", 'head and rest and host and !t.contains(" ")', 'head and rest and host'),
    ("url: an empty host passes", "packages/valid/Text.roc", 'host = !after.is_empty() and !after.starts_with("/") and', 'host = !after.is_empty() and'),
    ("url: a scheme may start with a digit", "packages/valid/Text.roc", 'head = scheme.first().map_ok(letter) == Ok(Bool.True)', 'head = !scheme.is_empty()'),
    ("step: the multiple test inverted", "packages/valid/Num.roc", 'v.rem_by(s).is_zero()) Ok(v)', '!v.rem_by(s).is_zero()) Ok(v)'),
    ("step: the code names the value, not the step", "packages/valid/Num.roc", 'Err(NotStep(s.to_str()))', 'Err(NotStep(v.to_str()))'),
    ("step: a zero step is not allowed through", "packages/valid/Num.roc", 'if (s.is_zero() or v.rem_by(s).is_zero())', 'if (v.rem_by(s).is_zero())'),
    ("step: the hint drops the step", "packages/valid/Num.roc", 'note: |h| { ..h, step: s.to_str() } })', 'note: |h| h })'),
    ("max_items off by one", "packages/valid/Schema.roc", 'if items.len() > n {', 'if items.len() >= n {'),
    ("max_items: TooMany reported as TooFew", "packages/valid/Schema.roc", 'code: TooMany(n) }]', 'code: TooFew(n) }]'),
    ("max_items: the hint drops the limit", "packages/valid/Schema.roc", 'hint = { ..Checked.blank({}), max_len: n }', 'hint = Checked.blank({})'),
    ("settle: more! issues are dropped", "packages/valid/Schema.roc", '_ => Err(found)', '_ => Ok(o)'),
    ("settle: a pass is an error", "packages/valid/Schema.roc", '[] => Ok(o)', '[] => Err(found)'),
    ("problem: a quote is not escaped", "packages/valid/Checked.roc", r'.replace_each("\"", "\\\"")', ''),
    ("problem: the path and message keys swapped", "packages/valid/Checked.roc", r'${quote(i.path)},\"message\":${quote(text(i.code))}', r'${quote(text(i.code))},\"message\":${quote(i.path)}'),
    ("problem: entries joined with a space", "packages/valid/Checked.roc", 'Str.join_with(issues.map(entry), ",")', 'Str.join_with(issues.map(entry), ", ")'),
]
killed = 0
for name, f, a, b in muts:
    d = os.path.join(root, ".tmp/mut/w")
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d + "/t")
    shutil.copytree("packages/valid", d + "/packages_valid")
    shutil.copy("tests/unit/ValidTests.roc", d + "/t/ValidTests.roc")
    open(d + "/t/main.roc", "w").write('package [ValidTests] {\n\tvalid: "../packages_valid/main.roc",\n}\n')
    p = os.path.join(d, f.replace("packages/valid", "packages_valid"))
    s = open(p).read()
    if a not in s:
        print("NOT APPLIED:", name)
        continue
    open(p, "w").write(s.replace(a, b, 1))
    r = subprocess.run(["timeout", "120", "tools/roc/roc", "test", "--specialize=yes", d + "/t/main.roc"], capture_output=True, text=True)
    out = r.stdout + r.stderr
    ok = "All (" in out and "passed" in out and "failed" not in out
    if not ok:
        killed += 1
    print("SURVIVED" if ok else "killed", "-", name, "|", [l for l in out.splitlines() if "fail" in l.lower() or "error" in l.lower()][:1])
print(killed, "of", len(muts))
sys.exit(0 if killed == len(muts) else 1)
