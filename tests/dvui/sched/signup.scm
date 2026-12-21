; Converted from tests/blitz/sched/signup.txt (and its DVUI twin
; tests/dvui/sched/signup.txt) by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10,
; SP4e). `on_click_run` (tests/blitz/sched/apps/signup.roc, from examples/dvui/signup_l3/signup.roc):
; an `Io` task with the script's route; its `io.write!` writes the status, then a
; `Ctx`-started task's identity end write.
(test "Sched signup"
  (setup
    (app "tests/blitz/sched/apps/signup.roc")
    (app "examples/dvui/signup_l3/signup.roc" dvui)
    (args "http://api.test")
    (seed 0)
    (hosts blitz dvui))
  (steps
    (only blitz dvui
      (host route POST "http://api.test/signup" 201 "ok" 80)
      (dispatch (css "#name") input "Ann")
      (dispatch (css "#email") input "ann@x.org"))
    (check (css "#agree"))
    (click (css "#submit"))
    (expect-text (css "main" :nth 0) "NameEmailAge30CountryUkrainePortugalGeorgiaI agreeSign upsending")
    (advance 79)
    (expect-text (css "main" :nth 0) "NameEmailAge30CountryUkrainePortugalGeorgiaI agreeSign upsending")
    (advance 1)
    (expect-text (css "main" :nth 0) "NameEmailAge30CountryUkrainePortugalGeorgiaI agreeSign upsent: 201")
    (only blitz dvui (host expect running 0))))
