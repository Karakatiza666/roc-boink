; Converted from tests/blitz/sets/labels.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Op 7 `n` 1 (a label scope, docs/BOINK_WRITES.md 3.1) must
; act as a plain scope until W1: the click in scope `settings` refreshes the hole in scope
; `settings.theme`. A gate since W1 (becdb64): before, the shared engine made every op 7 a
; keyed scope. zig build spec-blitz runs it (the sets of scripts/blitz.sh did before SP4c).
(test "Blitz sets/labels"
  (setup
    (app "tests/blitz/sets/labels.roc")
    (hosts blitz))
  (steps
    (expect-text (css "#count") "0")
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (click (css "#inc"))
    (expect-text (css "#count") "2")
    (expect-law)))
