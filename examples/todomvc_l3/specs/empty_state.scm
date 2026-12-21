; The list section and the footer exist only while there are todos (the TodoMVC spec); Enter on
; the empty input adds nothing. `(advance 400)` runs the FLIP animation of the rows that a removal
; or a filter moved (Anim.flip, 400 ms) to its end on the test clock, so each row is at its place
; before the next step. Was examples/todomvc_l3/tests/empty_state_test.roc. The web runner opens the
; page with its own style.css; one golden for build/OPT, build/boink-OPT (todomvc) and
; build/l3-sets-OPT. On the native runner too (no stylesheet there).
(test "TodoMVC: no list and no footer without todos"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts native web))
  (steps
    (expect-absent (css ".main"))
    (expect-absent (css ".footer"))
    (press (css ".new-todo") "Enter")
    (expect-absent (css ".main"))
    (fill (css ".new-todo") "Only todo")
    (press (css ".new-todo") "Enter")
    (expect-visible (css ".main"))
    (expect-visible (css ".footer"))
    (pointer-move (css ".todo-list li:nth-child(1)"))
    (click (css ".todo-list li:nth-child(1) .destroy"))
    (advance 400)
    (expect-absent (css ".main"))
    (expect-absent (css ".footer"))
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
