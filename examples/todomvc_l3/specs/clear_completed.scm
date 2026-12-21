; Clear completed: the button exists only while a todo is completed and removes the completed
; ones. `(advance 400)` runs the FLIP animation of the rows that a removal or a filter moved
; (Anim.flip, 400 ms) to its end on the test clock, so each row is at its place before the next
; step. Was examples/todomvc_l3/tests/clear_completed_test.roc. The web runner opens the page with
; its own style.css; one golden for build/OPT, build/boink-OPT (todomvc) and
; build/l3-sets-OPT. On the native runner too (no stylesheet there).
(test "TodoMVC: clear completed removes the completed todos"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts native web))
  (steps
    (fill (css ".new-todo") "First")
    (press (css ".new-todo") "Enter")
    (fill (css ".new-todo") "Second")
    (press (css ".new-todo") "Enter")
    (fill (css ".new-todo") "Third")
    (press (css ".new-todo") "Enter")
    (expect-absent (css ".clear-completed"))
    (check (css ".todo-list li:nth-child(1) .toggle"))
    (check (css ".todo-list li:nth-child(3) .toggle"))
    (expect-visible (css ".clear-completed"))
    (click (css ".clear-completed"))
    (advance 400)
    (expect-count (css ".todo-list li") 1)
    (expect-text (css ".todo-list li:nth-child(1) label") "Second")
    (expect-absent (css ".clear-completed"))
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
