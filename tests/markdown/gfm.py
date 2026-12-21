# Writes the data of SpecGfm.roc (tests/markdown/gfm.txt) from the GFM spec 0.29-gfm
# (github/cmark-gfm, test/spec.txt): the examples of the sections "Tables (extension)" and
# "Autolinks (extension)", each as
#
#   %%% example N
#   <markdown>%%% html
#   <html>%%% end
#
# N counts every example of the file, as cmark-gfm does. The spec shows a tab as `→`.
# Run by gfm.sh, which checks the spec's sha256. Usage: python3 -I gfm.py SPEC.txt OUT.
import sys

SECTIONS = ["Tables (extension)", "Autolinks (extension)"]
FENCE = "`" * 32
EXPECTED = 19


def main():
    spec, out = sys.argv[1], sys.argv[2]
    lines = open(spec, encoding="utf-8").read().split("\n")
    section = ""
    n = 0
    picked = []
    i = 0
    while i < len(lines):
        line = lines[i]
        if line.startswith("## "):
            section = line[3:].strip()
        if line.startswith(FENCE + " example"):
            n += 1
            md, html, cur = [], [], None
            cur = md
            i += 1
            while lines[i] != FENCE:
                if lines[i] == "." and cur is md:
                    cur = html
                else:
                    cur.append(lines[i])
                i += 1
            if section in SECTIONS:
                picked.append((n, "".join(l + "\n" for l in md).replace("→", "\t"), "".join(l + "\n" for l in html).replace("→", "\t")))
        i += 1
    if len(picked) != EXPECTED:
        sys.exit(f"gfm.py: {len(picked)} examples, {EXPECTED} expected")
    with open(out, "w", encoding="utf-8") as f:
        for n, md, html in picked:
            f.write(f"%%% example {n}\n{md}%%% html\n{html}%%% end\n")


main()
