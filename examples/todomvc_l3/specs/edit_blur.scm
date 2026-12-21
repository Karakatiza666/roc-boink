; Clicking away from an edit commits it, as Enter does. Was
; examples/todomvc_l3/tests/edit_blur_test.roc. The web runner opens the page with its own style.css;
; one golden for build/OPT, build/boink-OPT (todomvc) and build/l3-sets-OPT. On the native
; runner too (no stylesheet there).
(test "TodoMVC: a blur commits the edit"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts native web))
  (steps
    (fill (css ".new-todo") "Original")
    (press (css ".new-todo") "Enter")
    (dblclick (css ".todo-list li:nth-child(1) label"))
    (fill (css ".todo-list li:nth-child(1) .edit") "Committed by blur")
    (click (css "h1"))
    (expect-text (css ".todo-list li:nth-child(1) label") "Committed by blur")
    (expect-count (css ".todo-list li.editing") 0)
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
