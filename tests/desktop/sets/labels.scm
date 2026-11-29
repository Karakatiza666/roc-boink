; Converted from tests/desktop/sets/labels.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Op 7 `n` 1 (a label scope, docs/BOINK_WRITES.md 3.1) must
; act as a plain scope until W1: the click in scope `settings` refreshes the hole in scope
; `settings.theme`. A gate since W1 (becdb64): before, the shared engine made every op 7 a
; keyed scope. zig build spec-desktop runs it (the sets of scripts/desktop.sh did before SP4c).
(test "Desktop sets/labels"
  (setup
    (app "tests/desktop/sets/labels.roc")
    (hosts desktop))
  (steps
    (expect-text (css "#count") "0")
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (click (css "#inc"))
    (expect-text (css "#count") "2")
    (expect-law)))
