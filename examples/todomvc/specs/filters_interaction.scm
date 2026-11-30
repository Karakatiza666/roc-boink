; Changes under a filter: the view follows at once, and an edit edits the todo the view shows, not
; the one at that index of the whole list. `(advance 400)` runs the FLIP animation of the rows
; that a removal or a filter moved (Anim.flip, 400 ms) to its end on the test clock, so each row
; is at its place before the next step. Was examples/todomvc/tests/filters_interaction_test.roc.
; The web runner opens the page with its own style.css; one golden for build/OPT, build/boink-OPT
; (todomvc_tpl) and build/l3-sets-OPT. Web only: natively `check` of a todo under the Active
; filter fails with "the click did not change the checked state": the check removes the row from
; the view, and the native runner takes the element that went away as unchecked, a finding of
; SP5d.
(test "TodoMVC: changes while a filter is on"
  (setup
    (app "examples/todomvc/app.roc")
    (hosts web))
  (steps
    (fill (css ".new-todo") "One")
    (press (css ".new-todo") "Enter")
    (fill (css ".new-todo") "Two")
    (press (css ".new-todo") "Enter")
    (fill (css ".new-todo") "Three")
    (press (css ".new-todo") "Enter")
    (check (css ".todo-list li:nth-child(2) .toggle"))
    (click (css ".filters li:nth-child(2) a"))
    (advance 400)
    (check (css ".todo-list li:nth-child(1) .toggle"))
    (advance 400)
    (expect-count (css ".todo-list li") 1)
    (expect-text (css ".todo-list li:nth-child(1) label") "Three")
    (expect-text (css ".todo-count") "1 item left")
    (click (css ".filters li:nth-child(3) a"))
    (advance 400)
    (expect-text (css ".todo-list li:nth-child(1) label") "One")
    (dblclick (css ".todo-list li:nth-child(1) label"))
    (fill (css ".todo-list li:nth-child(1) .edit") "One edited")
    (press (css ".todo-list li:nth-child(1) .edit") "Enter")
    (expect-text (css ".todo-list li:nth-child(1) label") "One edited")
    (click (css ".filters li:nth-child(1) a"))
    (advance 400)
    (expect-count (css ".todo-list li") 3)
    (expect-text (css ".todo-list li:nth-child(1) label") "One edited")
    (expect-text (css ".todo-list li:nth-child(2) label") "Two")
    (expect-text (css ".todo-list li:nth-child(3) label") "Three")
    (expect-law)))
