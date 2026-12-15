"""Structural parity of an Android transcript with its macOS twin (PLAN.md A4).

Usage: parity.py ANDROID.out MACOS.out RULES.parity

The script maps the macOS transcript into the mobile vocabulary with the rules, then compares
it line by line with the Android transcript: steps, record counts by kind, views, hole calls,
blocks, tree dumps and the static render. Each difference must be a rule, and each rule must
be used. A rule line is `KIND ARGS # REASON`; a rule without a reason is an error.

  tag MAC MOBILE                    a tag of the macOS vocabulary and its mobile twin
  attr NAME "VALUE" NAME2 "VALUE2"  an attribute of the macOS vocabulary and its mobile twin
  drop NAME ["VALUE"]               an attribute that only one vocabulary has, or only that value
  count STEP KIND MAC MOBILE        a count of the `=` line of step STEP (1 is the first step)
"""
import re
import shlex
import sys


def load_rules(path):
    rules = []
    with open(path, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            line = line.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            body, sep, reason = line.partition(" # ")
            if not sep or not reason.strip():
                sys.exit(f"{path}:{n}: a rule needs a reason after ' # '")
            words = shlex.split(body)
            kinds = {"tag": (3,), "attr": (5,), "drop": (2, 3), "count": (5,)}
            if not words or len(words) not in kinds.get(words[0], ()):
                sys.exit(f"{path}:{n}: bad rule: {body}")
            rules.append({"n": n, "w": words, "used": False})
    return rules


ATTR_DUMP = re.compile(r' :([\w-]+) ("(?:[^"\\]|\\.)*")')
ATTR_HTML = re.compile(r' ([\w-]+)=("(?:[^"\\]|\\.)*")')


def rewrite_attrs(line, rules, pattern, fmt, mac):
    """Apply the attr and drop rules to the attributes of one line."""

    def one(m):
        name, value = m.group(1), m.group(2)
        for r in rules:
            w = r["w"]
            if w[0] == "drop" and w[1] == name and (len(w) == 2 or value == f'"{w[2]}"'):
                r["used"] = True
                return ""
            if mac and w[0] == "attr" and w[1] == name and value == f'"{w[2]}"':
                r["used"] = True
                return fmt.format(w[3], f'"{w[4]}"')
        return m.group(0)

    return pattern.sub(one, line)


def rewrite_tags(line, rules):
    for r in rules:
        w = r["w"]
        if w[0] != "tag":
            continue
        new = re.sub(rf"(?<=[(<]){re.escape(w[1])}\b|(?<=</){re.escape(w[1])}\b|(?<=> click ){re.escape(w[1])}\b|(?<=> choose ){re.escape(w[1])}\b", w[2], line)
        if new != line:
            r["used"] = True
            line = new
    return line


def normalize(lines, rules, mac):
    out = []
    for line in lines:
        if mac:
            line = rewrite_tags(line, rules)
        if line.lstrip().startswith("("):
            line = rewrite_attrs(line, rules, ATTR_DUMP, ' :{} {}', mac)
        elif not line.startswith(("> ", "= ")):
            # The static render, also the lines after a newline in an attribute value.
            line = rewrite_attrs(line, rules, ATTR_HTML, ' {}={}', mac)
        out.append(line)
    return out


def counts(line):
    """The `=` line as a map: record kinds, then views, calls, blocks, leaving, tasks."""
    head, _, tail = line[2:].partition("|")
    words = head.split() + tail.split()
    return {words[i]: words[i + 1] for i in range(0, len(words) - 1, 2)}


def main():
    android_path, mac_path, rules_path = sys.argv[1:4]
    rules = load_rules(rules_path)
    a = open(android_path, encoding="utf-8").read().splitlines()
    m = open(mac_path, encoding="utf-8").read().splitlines()
    a = normalize(a, rules, mac=False)
    m = normalize(m, rules, mac=True)
    bad = []
    if len(a) != len(m):
        bad.append(f"line count: android {len(a)}, macOS {len(m)}")
    step = 0
    for i, (x, y) in enumerate(zip(a, m), 1):
        if x.startswith("> "):
            step += 1
        if x.startswith("= ") and y.startswith("= "):
            ca, cm = counts(x), counts(y)
            for k in sorted(set(ca) | set(cm)):
                va, vm = ca.get(k, "0"), cm.get(k, "0")
                if va == vm:
                    continue
                rule = next((r for r in rules if r["w"] == ["count", str(step), k, vm, va]), None)
                if rule:
                    rule["used"] = True
                else:
                    bad.append(f"line {i} (step {step}): {k} android {va}, macOS {vm}")
        elif x != y:
            bad.append(f"line {i} (step {step}):\n  android: {x}\n  macOS:   {y}")
    for r in rules:
        if not r["used"]:
            bad.append(f"{rules_path}:{r['n']}: rule not used: {' '.join(r['w'])}")
    if bad:
        print(f"parity {android_path} vs {mac_path}: {len(bad)} difference(s) without a rule")
        for b in bad:
            print(b)
        sys.exit(1)
    print(f"parity {android_path} vs {mac_path}: equal under {len(rules)} rule(s)")


main()
