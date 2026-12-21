; Toggle-all from a mixed state completes every todo; it does not invert each one. Was
; examples/todomvc_l3/tests/toggle_all_mixed_test.roc. The web runner opens the page with its own
; style.css; one golden for build/OPT, build/boink-OPT (todomvc) and build/l3-sets-OPT. On the
; native runner too (no stylesheet there).
(test "TodoMVC: toggle-all from a mixed state completes all"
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
    (check (css ".toggle-all"))
    (expect-count (css ".todo-list li.completed") 3)
    (expect-text (css ".todo-count") "0 items left")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
