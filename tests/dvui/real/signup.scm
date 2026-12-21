; Converted from tests/dvui/real/signup.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). `on_click_run` (examples/dvui/signup_l3/signup.roc) on the real host
; (phase 12): the click starts an `Io` task, its request goes to the local server, its
; `io.write!` writes the status.
(test "DVUI real/signup"
  (setup
    (app "examples/dvui/signup_l3/signup.roc" dvui)
    (args "@BASE@/api")
    (hosts dvui))
  (steps
    (only dvui (host real))
    (fill (css "#name") "Ann")
    (fill (css "#email") "ann@x.org")
    (only dvui (host toggle "#agree"))
    (click (css "#submit"))
    (expect-text (css "window") "NameEmailAge30CountryUkrainePortugalGeorgiaI agreeSign upsending")
    (until 3000 (expect-text (css "window") "NameEmailAge30CountryUkrainePortugalGeorgiaI agreeSign upsent: 201"))
    (only dvui (host expect running 0))))
