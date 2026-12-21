; The title is trimmed: expect-text normalizes whitespace, so the exact title is read from the
; edit field, whose value is the title (expect-value is exact). A blank title adds nothing. Was
; examples/todomvc_l3/tests/add_trimming_test.roc. The web runner opens the page with its own
; style.css; one golden for build/OPT, build/boink-OPT (todomvc) and build/l3-sets-OPT. On the
; native runner too (no stylesheet there).
(test "TodoMVC: add trims the title, a blank title adds nothing"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts native web))
  (steps
    (fill (css ".new-todo") "  padded  ")
    (press (css ".new-todo") "Enter")
    (expect-text (css ".todo-list li:nth-child(1) label") "padded")
    (dblclick (css ".todo-list li:nth-child(1) label"))
    (expect-value (css ".todo-list li:nth-child(1) .edit") "padded")
    (press (css ".todo-list li:nth-child(1) .edit") "Escape")
    (fill (css ".new-todo") "   ")
    (press (css ".new-todo") "Enter")
    (expect-count (css ".todo-list li") 1)
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
