; Converted from tests/blitz/m3/signup.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: the DVUI signup intents
; (tests/dvui/scripts/signup.scm) on a real Blitz document (forms.roc): a show part for an
; invalid email, a disabled submit until the form is valid, radio buttons, a submit (Blitz's
; `submit`, patch 0001) that writes a pending status and starts a task (real mode: a 50 ms
; sleep, then a write).
(test "Blitz m3/signup"
  (setup
    (app "tests/blitz/m3/forms.roc")
    (hosts blitz))
  (steps
    (expect-attr (css "#send") "disabled" "")
    (expect-count (css ".error") 0)
    (only blitz (host type "#email" "ann"))
    (expect-count (css ".error") 1)
    (expect-text (css ".error") "Not an email")
    (only blitz (host type "#email" "@x.org"))
    (expect-count (css ".error") 0)
    (expect-value (css "#email") "ann@x.org")
    (click (css "#green"))
    (expect-text (css "#color") "green")
    (expect-attr (css "#send") "disabled" "")
    (only blitz (host toggle "#agree"))
    (expect-no-attr (css "#send") "disabled")
    ; A click on the disabled-no-more submit button submits the form.
    (click (css "#send"))
    (expect-text (css "#status") "sending")
    (until 2000 (expect-text (css "#status") "sent to ann@x.org (green)"))
    ; Unticking disables the button again, and Enter in the email field submits nothing: a
    ; disabled default button blocks implicit submission (KB2, as in Chromium). Ticked again,
    ; Enter clicks the button, which submits the form.
    (only blitz (host toggle "#agree"))
    (expect-attr (css "#send") "disabled" "")
    (only blitz (host focus "#email"))
    (press "Enter")
    (expect-text (css "#status") "sent to ann@x.org (green)")
    (only blitz (host toggle "#agree"))
    (only blitz (host focus "#email"))
    (press "Enter")
    (expect-text (css "#status") "sending")
    (until 2000 (expect-text (css "#status") "sent to ann@x.org (green)"))
    (expect-law)))
