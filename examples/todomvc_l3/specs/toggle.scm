; Toggling a todo completes it and takes it from the count; toggling back revives it. Was
; examples/todomvc_l3/tests/toggle_test.roc. The web runner opens the page with its own style.css;
; one golden for build/OPT, build/boink-OPT (todomvc) and build/l3-sets-OPT. On the native
; runner too (no stylesheet there).
(test "TodoMVC: toggle completes and revives a todo"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts native web))
  (steps
    (fill (css ".new-todo") "First")
    (press (css ".new-todo") "Enter")
    (fill (css ".new-todo") "Second")
    (press (css ".new-todo") "Enter")
    (check (css ".todo-list li:nth-child(1) .toggle"))
    (expect-count (css ".todo-list li.completed") 1)
    (expect-visible (css ".todo-list li:nth-child(1).completed"))
    (expect-text (css ".todo-count") "1 item left")
    (uncheck (css ".todo-list li:nth-child(1) .toggle"))
    (expect-count (css ".todo-list li.completed") 0)
    (expect-text (css ".todo-count") "2 items left")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
