; Converted from tests/dvui/real/search.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). examples/dvui/search_l3/search.roc on the real host (phase 12):
; an `effect` keyed by the query debounces with a real 250 ms sleep; each key cancels the previous
; task in its sleep; a 503 goes into the model; `ctx.latest!` + Stop.
(test "DVUI real/search"
  (setup
    (app "examples/dvui/search_l3/search.roc" dvui)
    (args "@BASE@/s")
    (hosts dvui))
  (steps
    (only dvui (host real))
    (expect-tasks " ")
    (fill (css "#query") "r")
    (fill (css "#query") "ro")
    (fill (css "#query") "roc")
    (expect-tasks " ")
    (expect-text (css "label" :nth 0) "searching...")
    (until 3000 (expect-text (css "label" :nth 0) "roc-lang"))
    (fill (css "#query") "x")
    (until 3000 (expect-text (css "label" :nth 0) "error: Status(503)"))
    (fill (css "#query") "")
    (expect-text (css "label" :nth 0) "")
    (only dvui (host expect running 0))
    ; ctx.latest!: the second input's keyed task; a new input replaces it; Stop cancels it.
    (fill (css "text_input" :nth 1) "r")
    (fill (css "text_input" :nth 1) "ro")
    (until 3000 (expect-text (css "label" :nth 1) "roc\nrocket"))
    (fill (css "text_input" :nth 1) "r")
    (click (css "button"))
    (wait 500)
    (expect-text (css "label" :nth 1) "roc\nrocket")
    (only dvui (host expect running 0))))
