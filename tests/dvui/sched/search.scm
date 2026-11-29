; Converted from tests/desktop/sched/search.txt (and its DVUI twin
; tests/dvui/sched/search.txt) by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10,
; SP4e). Debounced search (tests/desktop/sched/apps/search.roc, from examples/dvui/search.roc)
; in the simulation host: `load` keyed by the query (a new key cancels the old task in its
; sleep or in its request), and `ctx.latest!` + Stop. HTTP is the script's routes.
(test "Sched search"
  (setup
    (app "tests/desktop/sched/apps/search.roc")
    (app "examples/dvui/search.roc" dvui)
    (args "http://a.test")
    (seed 0)
    (hosts desktop dvui))
  (steps
    (only desktop dvui
      (host route GET "http://a.test/?q=r" 200 "rust\nruby" 40)
      (host route GET "http://a.test/?q=ro" 200 "roc\nrocket" 40)
      (host route GET "http://a.test/?q=roc" 200 "roc-lang" 120)
      (host route GET "http://a.test/?q=x" 503 "" 10))
    (expect-tasks " ")
    ; Typing: each key restarts the load (one task node "name key" " " for every key, `View.effect`); only the last one reaches its request.
    (only desktop dvui (dispatch (css "#query") input "r"))
    (expect-tasks " ")
    (advance 100)
    (only desktop dvui (dispatch (css "#query") input "ro"))
    (advance 100)
    (expect-text (css "label" :nth 0) "searching...")
    ; 250 ms after the last key the request goes; a key during the request cancels it.
    (advance 160)
    (only desktop dvui (dispatch (css "#query") input "roc"))
    (advance 249)
    (expect-text (css "label" :nth 0) "searching...")
    (advance 1)
    (advance 120)
    (expect-text (css "label" :nth 0) "roc-lang")
    ; An error status is written into the model as Failed.
    (only desktop dvui (dispatch (css "#query") input "x"))
    (advance 260)
    (expect-text (css "label" :nth 0) "error: Status(503)")
    ; The empty query loads at once.
    (only desktop dvui (dispatch (css "#query") input ""))
    (expect-text (css "label" :nth 0) "")
    ; ctx.latest!: the second input restarts its keyed task; Stop cancels it.
    (only desktop dvui (dispatch (css "input" :nth 1) input "ro"))
    ; Labels (C4e, as the DVUI script): the input's scope is `other other_hits`: its value hole and the hits label.
    (expect-calls 2)
    (advance 100)
    (only desktop dvui (dispatch (css "input" :nth 1) input "r"))
    (advance 300)
    ; The task's writes keep the scope of the handler that started it: the same 2 holes (5 with all).
    (expect-calls 2)
    (expect-text (css "label" :nth 1) "rust\nruby")
    (only desktop dvui (dispatch (css "input" :nth 1) input "ro"))
    (advance 260)
    (click (css "button"))
    (advance 100)
    (expect-text (css "label" :nth 1) "rust\nruby")
    (only desktop dvui (host expect running 0))))
