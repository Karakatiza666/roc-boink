; A double click edits a todo from its title; Enter trims and saves it, and the other todos stay.
; The exact saved title is read from the next edit's field (expect-value is exact). Was
; examples/todomvc_l3/tests/edit_test.roc. The web runner opens the page with its own style.css; one
; golden for build/OPT, build/boink-OPT (todomvc) and build/l3-sets-OPT. On the native runner
; too (no stylesheet there).
(test "TodoMVC: a double click edits, Enter trims and saves"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts native web))
  (steps
    (fill (css ".new-todo") "Buy milk")
    (press (css ".new-todo") "Enter")
    (fill (css ".new-todo") "Walk the dog")
    (press (css ".new-todo") "Enter")
    (dblclick (css ".todo-list li:nth-child(1) label"))
    (expect-visible (css ".todo-list li:nth-child(1).editing"))
    (expect-value (css ".todo-list li:nth-child(1) .edit") "Buy milk")
    (fill (css ".todo-list li:nth-child(1) .edit") "  Buy oat milk  ")
    (press (css ".todo-list li:nth-child(1) .edit") "Enter")
    (expect-text (css ".todo-list li:nth-child(1) label") "Buy oat milk")
    (expect-count (css ".todo-list li.editing") 0)
    (expect-text (css ".todo-list li:nth-child(2) label") "Walk the dog")
    (dblclick (css ".todo-list li:nth-child(1) label"))
    (expect-value (css ".todo-list li:nth-child(1) .edit") "Buy oat milk")
    (press (css ".todo-list li:nth-child(1) .edit") "Escape")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
