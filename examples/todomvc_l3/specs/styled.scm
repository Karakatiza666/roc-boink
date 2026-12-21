; The L3 TodoMVC (examples/todomvc_l3) on its page as served, with its own style.css
; (docs/BOINK_SPECS.md 6.11): the spec has no `(bare)`, so the stylesheet hides a todo's
; destroy button until the pointer is over the todo (`.todo-list li .destroy { display:
; none; }`). The web runner's mutant that always opens the page `bare` fails at the
; `expect-css` line.
(test "TodoMVC: the page's own stylesheet"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts web))
  (steps
    (fill (css ".new-todo") "a")
    (press "Enter")
    (expect-count (css ".todo-list>li") 1)
    (expect-visible (css ".todo-list>li .view"))
    (expect-css (css ".todo-list>li .destroy") display "none")
    (expect-absent (css ".todo-list>li .destroy"))
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
