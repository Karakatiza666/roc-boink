# Writes the data of Spec.roc (tests/plugin/markdown/commonmark.txt) from spec.json of the
# CommonMark spec 0.31.2: the examples that the markdown plugin covers, each as
#
#   %%% example N
#   <markdown>%%% html
#   <html>%%% end
#
# Run by spec.sh, which checks the spec's sha256. Usage: python3 -I spec.py SPEC.json OUT.
import json
import sys

# The sections that the tests read (None: all), and the examples skipped there, with why.
SECTIONS = {
    "Tabs", "Precedence", "Thematic breaks", "ATX headings", "Setext headings", "Indented code blocks",
    "Fenced code blocks", "HTML blocks", "Paragraphs", "Blank lines", "Block quotes", "List items", "Lists",
}
SKIPPED = {
    "inline content (emphasis, code spans, inline HTML): step M2": [56, 66, 80, 81, 82, 121, 138, 145, 148, 152, 155, 167, 168, 176, 177, 187, 188],
    "escapes and hard breaks: step M3": [65, 76, 102, 106, 226],
    "link reference definitions: step M2": [317],
}
# Covered: 1-11, 42-55, 57-64, 67-75, 77-79, 83-101, 103-105, 107-120, 122-137, 139-144,
# 146-147, 149-151, 153-154, 156-166, 169-175, 178-186, 189-191, 219-225, 227-316, 318-326.
COVERED = 246


def main():
    spec, out = sys.argv[1], sys.argv[2]
    examples = json.load(open(spec, encoding="utf-8"))
    skipped = {n for nums in SKIPPED.values() for n in nums}
    covered = [e for e in examples if (SECTIONS is None or e["section"] in SECTIONS) and e["example"] not in skipped]
    if len(examples) != 652 or len(covered) != COVERED:
        sys.exit(f"spec.py: {len(examples)} examples, {len(covered)} covered; 652 and {COVERED} expected")
    with open(out, "w", encoding="utf-8") as f:
        for e in covered:
            f.write(f"%%% example {e['example']}\n{e['markdown']}%%% html\n{e['html']}%%% end\n")


main()
