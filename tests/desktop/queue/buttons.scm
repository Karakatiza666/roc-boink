; Converted from tests/desktop/queue/buttons.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/buttons"
  (setup
    (app "tests/desktop/queue/buttons.roc")
    (hosts desktop))
  (steps
    (size 400 300)
    ; Desktop work queue Q3i (docs/gpu/blitz-design.md 12): HTML, button layout: "If the
    ; computed value of 'inline-size' is 'auto', then the used value is the fit-content inline
    ; size." A `display: block` button with `width: auto` takes its content's width (60 px), not
    ; its 300 px container's (Blitz patch 0053). Chromium gives the same rects
    ; for the same markup (measured 2026-11-26, Playwright's headless Chromium).
    (expect-rect (css "#block") 0 0 60 20)
    ; Auto margins centre it: (300 - 60) / 2.
    (expect-rect (css "#centred") 120 20 60 20)
    ; Guards: a set width stays; in flex and grid layout the alignment stretches the button.
    (expect-rect (css "#wide") 0 40 300 20)
    (expect-rect (css "#in-column") 0 60 300 20)
    (expect-rect (css "#in-grid") 0 80 300 20)
    (click (css "#block"))
    (click (css "#centred"))
    (expect-text (css "#log") "block|centred")
    (expect-law)))
