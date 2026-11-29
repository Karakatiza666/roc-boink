; Converted from tests/desktop/m3/signup.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: the DVUI signup intents
; (tests/dvui/scripts/signup.scm) on a real Blitz document (forms.roc): a show part for an
; invalid email, a disabled submit until the form is valid, radio buttons, a submit (Blitz's
; `submit`, patch 0001) that writes a pending status and starts a task (real mode: a 50 ms
; sleep, then a write).
(test "Desktop m3/signup"
  (setup
    (app "tests/desktop/m3/forms.roc")
    (hosts desktop))
  (steps
    (expect-attr (css "#send") "disabled" "")
    (expect-count (css ".error") 0)
    (only desktop (host type "#email" "ann"))
    (expect-count (css ".error") 1)
    (expect-text (css ".error") "Not an email")
    (only desktop (host type "#email" "@x.org"))
    (expect-count (css ".error") 0)
    (expect-value (css "#email") "ann@x.org")
    (click (css "#green"))
    (expect-text (css "#color") "green")
    (expect-attr (css "#send") "disabled" "")
    (only desktop (host toggle "#agree"))
    (expect-no-attr (css "#send") "disabled")
    ; A click on the disabled-no-more submit button submits the form.
    (click (css "#send"))
    (expect-text (css "#status") "sending")
    (until 2000 (expect-text (css "#status") "sent to ann@x.org (green)"))
    ; Unticking disables the button again; Enter in the email field still submits (the form
    ; has one text field, so Enter submits it implicitly).
    (only desktop (host toggle "#agree"))
    (expect-attr (css "#send") "disabled" "")
    (only desktop (host focus "#email"))
    (press "Enter")
    (expect-text (css "#status") "sending")
    (until 2000 (expect-text (css "#status") "sent to ann@x.org (green)"))
    (expect-law)))
