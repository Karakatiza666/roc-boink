; Escape ends an edit and keeps the title; the thrown-away draft does not reach the next edit. Was
; examples/todomvc_l3/tests/edit_cancel_test.roc. The web runner opens the page with its own
; style.css; one golden for build/OPT, build/boink-OPT (todomvc) and build/l3-sets-OPT. On the
; native runner too (no stylesheet there).
(test "TodoMVC: Escape cancels the edit"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts native web))
  (steps
    (fill (css ".new-todo") "Keep me")
    (press (css ".new-todo") "Enter")
    (dblclick (css ".todo-list li:nth-child(1) label"))
    (fill (css ".todo-list li:nth-child(1) .edit") "Throw this away")
    (press (css ".todo-list li:nth-child(1) .edit") "Escape")
    (expect-text (css ".todo-list li:nth-child(1) label") "Keep me")
    (expect-count (css ".todo-list li.editing") 0)
    (dblclick (css ".todo-list li:nth-child(1) label"))
    (expect-value (css ".todo-list li:nth-child(1) .edit") "Keep me")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
