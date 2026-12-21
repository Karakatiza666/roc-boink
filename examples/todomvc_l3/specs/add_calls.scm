; An add calls 12 holes on every web build (L3, template, L3 with sets): the read sets skip
; the holes the add does not reach. Was the count check of examples/todomvc_l3/tests/add_test.roc
; (add.scm has the rest). One golden for build/OPT, build/boink-OPT (todomvc) and
; build/l3-sets-OPT. Web only: the native TestHost has no read sets, so every reachable scope
; refreshes and its count is the model's own (16; docs/BOINK_SPECS.md 5).
(test "TodoMVC: an add calls 12 holes"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (hosts web))
  (steps
    (fill (css ".new-todo") "Buy milk")
    (press (css ".new-todo") "Enter")
    (fill (css ".new-todo") "Walk the dog")
    (press (css ".new-todo") "Enter")
    (expect-count (css ".todo-list li") 2)
    (expect-calls 12)
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
