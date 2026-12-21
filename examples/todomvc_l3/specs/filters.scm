; The filter links: All starts selected, Active and Completed show their todos, the count is over
; all todos. `(advance 400)` runs the FLIP animation of the rows that a removal or a filter moved
; (Anim.flip, 400 ms) to its end on the test clock, so each row is at its place before the next
; step. Was examples/todomvc_l3/tests/filters_test.roc. The web runner opens the page with its own
; style.css; one golden for build/OPT, build/boink-OPT (todomvc) and build/l3-sets-OPT. On the
; native runner too (no stylesheet there).
(test "TodoMVC: the filters show their todos"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts native web))
  (steps
    (fill (css ".new-todo") "One")
    (press (css ".new-todo") "Enter")
    (fill (css ".new-todo") "Two")
    (press (css ".new-todo") "Enter")
    (fill (css ".new-todo") "Three")
    (press (css ".new-todo") "Enter")
    (check (css ".todo-list li:nth-child(2) .toggle"))
    (expect-visible (css ".filters li:nth-child(1) a.selected"))
    (click (css ".filters li:nth-child(2) a"))
    (advance 400)
    (expect-count (css ".todo-list li") 2)
    (expect-text (css ".todo-list li:nth-child(1) label") "One")
    (expect-text (css ".todo-list li:nth-child(2) label") "Three")
    (expect-visible (css ".filters li:nth-child(2) a.selected"))
    (expect-text (css ".todo-count") "2 items left")
    (click (css ".filters li:nth-child(3) a"))
    (advance 400)
    (expect-count (css ".todo-list li") 1)
    (expect-text (css ".todo-list li:nth-child(1) label") "Two")
    (click (css ".filters li:nth-child(1) a"))
    (advance 400)
    (expect-count (css ".todo-list li") 3)
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
