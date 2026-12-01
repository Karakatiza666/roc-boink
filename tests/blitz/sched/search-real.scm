; Converted from tests/blitz/sched/search-real.txt by scripts/spec-from-txt.py sched
; (docs/BOINK_SPECS.md 6.10, SP4e). Real mode (milestone M1) on
; tests/blitz/sched/apps/search.roc: the wall clock, timers on it, the completion queue's
; loop and a request answered by a `route` line (real HTTP is M4). No golden trace (wall-clock
; times go to stderr with BOINK_TRACE=1); the steps must pass with these waits, which are long
; against the 250 ms debounce and 50 ms route.
(test "Sched search-real"
  (setup
    (app "tests/blitz/sched/apps/search.roc")
    (args "http://a.test")
    (hosts blitz))
  (steps
    (only blitz
      (host real)
      (host route GET "http://a.test/?q=roc" 200 "roc-lang" 50)
      (dispatch (css "#query") input "roc"))
    (expect-text (css "label" :nth 0) "searching...")
    (only blitz (host expect running 1))
    (wait 1500)
    (expect-text (css "label" :nth 0) "roc-lang")
    (only blitz
      (host expect running 0)
      ; A key during the debounce cancels the task; the empty query loads at once.
      (dispatch (css "#query") input "ro"))
    (wait 50)
    (only blitz (dispatch (css "#query") input ""))
    (expect-text (css "label" :nth 0) "")
    (only blitz
      (host expect running 0)
      ; ctx.latest! and Stop in real mode.
      (dispatch (css "input" :nth 1) input "roc")
      (host expect running 1))
    (click (css "button"))
    (only blitz (host expect running 0))))
