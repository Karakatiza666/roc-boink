; Converted from tests/desktop/queue/svg_tpl.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/svg_tpl"
  (setup
    (app "tests/desktop/queue/svg_tpl/app.roc")
    (hosts desktop))
  (steps
    (size 480 400)
    ; Desktop work queue Q0 (docs/gpu/blitz-design.md 12) in a template app (svg_tpl/Pic.boink,
    ; boink on the `ops` flavor): the repro of the app that found it (each items in an svg: in
    ; the DOM, 0 pixels), plus an `{#if}` branch in an svg and a foreignObject with HTML in it.
    ; svg.txt has the same cases for an L3 view, and MathML.
    (only desktop
      (host expect ns "#static-path" svg)
      (host expect ink "#static" 360 440))
    (expect-count (css "#each path") 2)
    (only desktop
      (host expect ns "#p0" svg)
      (host expect ns "#p1" svg)
      (host expect ink "#each" 720 880)
      (host expect ink "#per-item" 720 880))
    (click (css "#add"))
    (click (css "#add"))
    (expect-count (css "#each path") 4)
    (only desktop
      (host expect ns "#p3" svg)
      (host expect ink "#each" 900 1100)
      (host expect ns "#sw-rect" svg)
      (host expect ink "#switch" 720 880))
    (click (css "#mode"))
    (only desktop
      (host expect ns "#sw-circle" svg)
      (host expect ink "#switch" 250 380))
    (click (css "#fo"))
    (only desktop (host expect ns "#fo-el" svg))
    (expect-attr (css "#fo-el") "width" "100")
    (only desktop (host expect ns "#fo-p" html))
    (expect-text (css "#fo-p") "in")
    (expect-law)))
