; Upstream's hover.scm: the pointer over a hover target names its colour, and leaving clears
; it. `pointer-move` is the synthetic pointer of the spec: it puts the pointer at an element,
; and the host sends `leave` to the hover targets it left, innermost first, then `enter` to
; those it joined, outermost first (a real pointer is not on the runner). The swatches are the
; `hover` elements of the Styles page in order: red, orange, yellow, green, teal, blue, indigo,
; purple, pink, slate.
(test "Gallery: hover"
  (setup
    (app "examples/macos/gallery_tpl/app.roc" macos))
  (steps
    (select-option (role radiogroup :name "") "Styles")
    (expect-visible (text "Point at a colour to name it"))
    (pointer-move (css "hover" :nth 3))
    (expect-visible (text "Green"))
    (pointer-move (css "hover" :nth 9))
    (expect-visible (text "Slate"))
    (expect-absent (text "Green"))
    (pointer-move (text "COLOURS"))
    (expect-visible (text "Point at a colour to name it"))
    (pointer-move (css "hover" :nth 0))
    (expect-visible (text "Red"))
    (pointer-move (css "box" :nth 2))
    (expect-visible (text "Red"))
    (pointer-move (text "Large Title"))
    (expect-visible (text "Point at a colour to name it"))
    (expect-law)))
