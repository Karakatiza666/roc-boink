; Adding todos: each is listed last, the input clears, the count follows. Was
; examples/todomvc_l3/tests/add_test.roc; its hole count is add_calls.scm. The web runner opens
; the page with its own style.css; one golden for build/OPT, build/boink-OPT (todomvc) and
; build/l3-sets-OPT. On the native runner too (no stylesheet there): the add empties `draft`,
; and the value prop that write changes replaces the typed text, as in a browser.
(test "TodoMVC: add lists the todo, clears the input, counts it"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts native web))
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
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
