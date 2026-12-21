; Converted from tests/dvui/scripts/signup.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Sign-up (examples/dvui/signup_l3/signup.roc) through the engine
; (phase 7): text input events, a show part, a slider, a select, a checkbox, a disabled flag,
; and a handler with a Ctx whose reply effect starts a task (recorded, not run: the scheduler
; is phase 10).
(test "DVUI scripts/signup"
  (setup
    (app "examples/dvui/signup_l3/signup.roc" dvui)
    (args "http://127.0.0.1:9")
    (hosts dvui dvui-walk))
  (steps
    (expect-attr (css "#submit") "disabled" "")
    (expect-count (css "label.error") 0)
    (fill (css "#name") "Ann")
    (expect-attr (css "#name") "value" "Ann")
    ; The name's scope: its value hole and the button's disabled hole (9 before the labels;
    ; TestHost, with no read sets, calls all 9: tests/unit/dvui/Form.roc).
    (expect-calls 2)
    ; An invalid email shows the error part; a valid one hides it again.
    (fill (css "#email") "ann")
    (expect-count (css "label.error") 1)
    (expect-text (css "label.error") "Not an email")
    (expect-blocks 2)
    (fill (css "#email") "ann@x.org")
    (expect-count (css "label.error") 0)
    (expect-blocks 1)
    (only dvui dvui-walk (host slide "#age" 42))
    (expect-attr (css "#age") "value" "42")
    (only dvui dvui-walk (host pick "#country" pt))
    (expect-attr (css "#country") "selected" "pt")
    (only dvui dvui-walk (host toggle "#agree"))
    (expect-checked (css "#agree") true)
    (expect-no-attr (css "#submit") "disabled")
    (only dvui dvui-walk (host expect started 0))
    (click (css "#submit"))
    ; `.writes("status")`: the click writes `status` only: the status and disabled holes (6 with the button's scope).
    (expect-calls 2)
    (only dvui dvui-walk (host expect started 1))
    (expect-text (css "window") "NameEmailAge42CountryUkrainePortugalGeorgiaI agreeSign upsending")
    ; The model echoes the input: the value cell does not change, nothing is written.
    (fill (css "#name") "Ann")
    (expect-attr (css "#name") "value" "Ann")
    (only dvui dvui-walk (host toggle "#agree"))
    (expect-checked (css "#agree") false)
    (expect-attr (css "#submit") "disabled" "")
    (fill (css "#email") "")
    (expect-count (css "label.error") 0)
    (expect-law)))
