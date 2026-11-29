; Converted from tests/desktop/m3/layout.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: layout on a real Blitz document (layout.roc),
; as rect goldens: a flex row with a spacer, a two-column grid, a stack of absolute layers,
; wrapping text, a scrolling list, the tab pane (the intents of the DVUI layout and flexgrid
; goldens; their rects are not reusable: another layout engine and font). Then the second tab:
; only the pane's rects change.
(test "Desktop m3/layout"
  (setup
    (app "tests/desktop/m3/layout.roc")
    (hosts desktop))
  (steps
    (only desktop (host expect rects "tests/desktop/m3/goldens/layout.rects"))
    (expect-rect (css "#l2") 18 135 50 30)
    (expect-rect (css "#cell2") 168 49 304 30)
    (click (css "#tab-b"))
    (expect-count (css "#pane-a") 0)
    (only desktop (host expect rects "tests/desktop/m3/goldens/layout-tab-b.rects"))
    (expect-law)))
