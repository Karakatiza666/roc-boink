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
SECTIONS = None
SKIPPED = {
    "backslash escapes: step M3": [12, 14, 15, 16, 24, 65, 66, 76, 102, 106, 194, 437, 440, 449, 452, 493, 515, 529, 545, 550, 563, 592, 593, 606, 632],
    "entity and numeric character references: step M3": [25, 26, 27, 32, 33, 34, 37, 38, 39, 40, 41, 503, 506],
    "hard line breaks: step M3": [226, 633, 634, 635, 636, 637, 638, 639],
    "Unicode case folding of link labels (the plugin folds ASCII only)": [206, 540],
}
# Covered: the 604 others of the 652.
COVERED = 604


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
