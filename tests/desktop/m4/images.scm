; Converted from tests/desktop/m4/images.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M4: a remote `<img>` is refused (never
; downloaded; reported once), an image from bytes the app got at run time shows once a task
; added them as an asset (images.roc).
(test "Desktop m4/images"
  (setup
    (app "tests/desktop/m4/images.roc")
    (hosts desktop))
  (steps
    (only desktop (host expect refused "https://example.com/logo.png"))
    (expect-rect (css "#remote") 8 71 0 0)
    (until 2000 (expect-attr (css "#data") "src" "asset:dot.svg"))
    (wait 50)
    (expect-rect (css "#data") 8 130 40 20)))
