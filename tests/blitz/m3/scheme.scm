; Converted from tests/blitz/m3/scheme.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: the system colour scheme on a real Blitz
; document (layout.roc), the DVUI windows intent (`scheme light|dark`): `prefers-color-scheme:
; dark` applies live.
(test "Blitz m3/scheme"
  (setup
    (app "tests/blitz/m3/layout.roc")
    (hosts blitz))
  (steps
    (expect-css (css "body") background-color "rgb(255, 255, 255)")
    (scheme dark)
    (expect-css (css "body") background-color "rgb(20, 20, 24)")
    (expect-css (css "#wrap") color "rgb(220, 220, 220)")
    (only blitz (host expect pixels "tests/blitz/m3/goldens/layout-dark.png"))
    (scheme light)
    (expect-css (css "body") color "rgb(20, 20, 20)")
    (expect-law)))
