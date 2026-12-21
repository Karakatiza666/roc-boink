; Destroy: the button shows on hover (style.css), so the pointer goes over the todo first, as a
; user's would. `(advance 400)` runs the FLIP animation of the rows that a removal or a filter
; moved (Anim.flip, 400 ms) to its end on the test clock, so each row is at its place before the
; next step. Was examples/todomvc_l3/tests/destroy_test.roc. The web runner opens the page with its
; own style.css; one golden for build/OPT, build/boink-OPT (todomvc) and build/l3-sets-OPT. On
; the native runner too (no stylesheet there).
(test "TodoMVC: destroy removes the todo"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts native web))
  (steps
    (fill (css ".new-todo") "First")
    (press (css ".new-todo") "Enter")
    (fill (css ".new-todo") "Second")
    (press (css ".new-todo") "Enter")
    (pointer-move (css ".todo-list li:nth-child(1)"))
    (click (css ".todo-list li:nth-child(1) .destroy"))
    (advance 400)
    (expect-count (css ".todo-list li") 1)
    (expect-text (css ".todo-list li:nth-child(1) label") "Second")
    (expect-text (css ".todo-count") "1 item left")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
