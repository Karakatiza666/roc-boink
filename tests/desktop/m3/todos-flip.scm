; Converted from tests/desktop/m3/todos-flip.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Step A10 (docs/ANIMATION_DESIGN.md 8.8): the todos of
; examples/desktop/todos.roc have `Html.animate(Anim.flip({}))` (`html.Anim`, a `keyframes`
; FLIP). A remove (the item's own `on_click_remove`) slides the todos after it up to their
; places: 400 ms, Svelte's cubic out (`cubic-bezier(0.33, 1, 0.68, 1)`). An add at the end
; moves nothing. The web half is tests/parity/specs/todos_flip.scm.
(test "Desktop m3/todos-flip"
  (setup
    (app "examples/desktop/todos.roc")
    (hosts desktop))
  (steps
    (only desktop (host type "#new" "milk"))
    (press "Enter")
    (only desktop (host type "#new" "eggs"))
    (press "Enter")
    (only desktop (host type "#new" "bread"))
    (press "Enter")
    (expect-count (css "#list > div") 3)
    (expect-attr (css "#list > div" :nth 0) "data-boink-animate" "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}")
    (expect-animating false)
    ; The rows are 36 px apart (32 px high, a 4 px gap).
    (expect-rect (css "#list > div" :nth 1) 16 94 448 32)
    (expect-rect (css "#list > div" :nth 2) 16 130 448 32)
    (click (css "#list button.remove" :nth 0))
    (expect-count (css "#list > div") 2)
    ; Each starts at its old place, 36 px lower, and slides up.
    (expect-css (css "#list > div" :nth 0) transform "matrix(1, 0, 0, 1, 0, 36)")
    (expect-css (css "#list > div" :nth 1) transform "matrix(1, 0, 0, 1, 0, 36)")
    (expect-animating true)
    (advance 400)
    (expect-animating false)
    (expect-css (css "#list > div" :nth 0) transform "none")
    (expect-css (css "#list > div" :nth 1) transform "none")
    (expect-rect (css "#list > div" :nth 0) 16 58 448 32)
    (expect-rect (css "#list > div" :nth 1) 16 94 448 32)
    (expect-law)
    ; A remove of the last todo moves nothing.
    (click (css "#list button.remove" :nth 1))
    (expect-count (css "#list > div") 1)
    (expect-animating false)
    (expect-law)))
