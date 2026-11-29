; Converted from tests/desktop/queue/svg.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/svg"
  (setup
    (app "tests/desktop/queue/svg.roc")
    (hosts desktop))
  (steps
    (size 480 400)
    ; Desktop work queue Q0 (docs/gpu/blitz-design.md 12): a template part cloned into an `svg`
    ; is parsed in the SVG namespace, one cloned into a `foreignObject` or a MathML `mi` in
    ; the HTML one (the fragment parsing algorithm with the insertion parent as its context, as
    ; `runtime.js` `childNs` does on the web). Before the fix every part was parsed alone in
    ; HTML context: the each's paths were HTML elements in the svg and Blitz drew none.
    ;
    ; The root's static svg (parsed with its svg): drawn.
    (only desktop
      (host expect ns "#static-path" svg)
      (host expect ink "#static" 360 440))
    ; Each items cloned into the svg: SVG elements, drawn (two 20x20 squares).
    (expect-count (css "#each path") 2)
    (only desktop
      (host expect ns "#p0" svg)
      (host expect ns "#p1" svg)
      (host expect ink "#each" 720 880)
      ; The workaround (one svg per item): the same ink.
      (host expect ink "#per-item" 720 880))
    ; Items added after the first mount: one 10x10 square each.
    (click (css "#add"))
    (click (css "#add"))
    (expect-count (css "#each path") 4)
    (only desktop
      (host expect ns "#p3" svg)
      (host expect ink "#each" 900 1100)
      ; A switch branch cloned into the svg: a 40x20 rect, then a circle of radius 10.
      (host expect ns "#sw-rect" svg)
      (host expect ink "#switch" 720 880))
    (click (css "#mode"))
    (only desktop
      (host expect ns "#sw-circle" svg)
      (host expect ink "#switch" 250 380))
    (click (css "#mode"))
    (only desktop
      (host expect ns "#sw-rect" svg)
      (host expect ink "#switch" 720 880))
    ; A foreignObject cloned into the svg is SVG; its children are HTML again, also a part
    ; cloned into it later; in MathML, `mi` is MathML and a part in it HTML.
    (click (css "#fo"))
    (only desktop
      (host expect ns "#fo-el" svg)
      (host expect ns "#fo-div" html)
      (host expect ns "#mi" math))
    (click (css "#inner"))
    (only desktop
      (host expect ns "#fo-p" html)
      (host expect ns "#mi-span" html))
    (expect-text (css "#fo-p") "in")
    ; Removing and cloning again keeps the namespaces (one parse per template and namespace).
    (click (css "#fo"))
    (expect-count (css "#fo-el") 0)
    (click (css "#fo"))
    (only desktop
      (host expect ns "#fo-el" svg)
      (host expect ns "#fo-p" html)
      (host expect ns "#mi" math))
    (expect-law)))
