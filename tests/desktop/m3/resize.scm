; Converted from tests/desktop/m3/resize.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: a resize on a real Blitz document
; (layout.roc), the DVUI flexgrid-wide intent: under 400 px the grid folds into one column (a
; media query); the window `resize` subscription counts. Rect golden of the narrow layout;
; back at 480 the rects are the first golden's again.
(test "Desktop m3/resize"
  (setup
    (app "tests/desktop/m3/layout.roc")
    (hosts desktop))
  (steps
    (expect-text (css "#status") "picked ; scrolled no; resized 0; saves 0")
    (only desktop (host resize 360 640))
    (expect-text (css "#status") "picked ; scrolled no; resized 1; saves 0")
    (only desktop
      (host expect rects "tests/desktop/m3/goldens/layout-narrow.rects")
      (host resize 480 640)
      (host expect rects "tests/desktop/m3/goldens/layout.rects"))
    (expect-law)))
