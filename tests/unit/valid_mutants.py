import subprocess, shutil, os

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
    r = subprocess.run(["scripts/job.sh", "heavy", "--timeout", "120", "--", "tools/roc/roc", "test", d + "/t/main.roc"], capture_output=True, text=True)
    out = r.stdout + r.stderr
    ok = "All (" in out and "passed" in out and "failed" not in out
    if not ok:
        killed += 1
    print("SURVIVED" if ok else "killed", "-", name, "|", [l for l in out.splitlines() if "fail" in l.lower() or "error" in l.lower()][:1])
print(killed, "of", len(muts))
