; Adding todos: each is listed last, the input clears, the count follows. An add calls 12 holes on
; every build (L3, template, L3 with sets). Was examples/todomvc/tests/add_test.roc. The web
; runner opens the page with its own style.css; one golden for build/OPT, build/boink-OPT
; (todomvc_tpl) and build/l3-sets-OPT. Web only: natively the new-todo field keeps the typed text
; after the add empties `draft` (`expect-value` gets "Buy milk"; the value prop the app writes
; does not reach the native field state), a finding of SP5d.
(test "TodoMVC: add lists the todo, clears the input, counts it"
  (setup
    (app "examples/todomvc/app.roc")
    (hosts web))
  (steps
    (fill (css ".new-todo") "Buy milk")
    (press (css ".new-todo") "Enter")
    (expect-text (css ".todo-list li:nth-child(1) label") "Buy milk")
    (expect-value (css ".new-todo") "")
    (expect-text (css ".todo-count") "1 item left")
    (fill (css ".new-todo") "Walk the dog")
    (press (css ".new-todo") "Enter")
    (expect-count (css ".todo-list li") 2)
    (expect-text (css ".todo-list li:nth-child(2) label") "Walk the dog")
    (expect-text (css ".todo-count") "2 items left")
    (expect-calls 12)
    (expect-law)))
