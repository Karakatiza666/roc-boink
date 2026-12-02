; KB2 (docs/BOINK_CONSOLIDATE.md): Enter in a form field submits as HTML's implicit submission
; says, with Chromium as the reference, on the web and Blitz runners with the same lines (Blitz
; patch 0058). The default button is the form's first submit button in tree order: Enter clicks
; it and its click submits the form; a disabled one submits nothing. A form with no submit
; button is submitted only from its one field that blocks implicit submission (an input with no
; type is a text field). Enter in a checkbox, a radio button, a range or a date clicks the
; default button too. `#log` holds `ID.click` for a button and `ID.submit` for a form.
(test "KB2 implicit submission by Enter"
  (setup
    (app "tests/parity/submit/app.roc")
    (hosts web blitz))
  (steps
    (expect-text (css "#log") "none")
    ; The default button is disabled: nothing.
    (press (css "#dis-t") "Enter")
    (expect-focused (css "#dis-t"))
    (expect-text (css "#log") "none")
    ; One field with no type and no button: submitted. Two such fields: not.
    (press (css "#one-t") "Enter")
    (expect-text (css "#log") "one.submit")
    (click (css "#clear"))
    (press (css "#two-a") "Enter")
    (press (css "#two-b") "Enter")
    (expect-text (css "#log") "none")
    ; A login form: Enter in either field clicks the button once, and the form is submitted.
    (fill (css "#login-user") "ada")
    (press (css "#login-user") "Enter")
    (expect-text (css "#log") "login-go.click login.submit")
    (click (css "#clear"))
    (press (css "#login-pass") "Enter")
    (expect-text (css "#log") "login-go.click login.submit")
    (expect-focused (css "#login-pass"))
    ; The first submit button, not the button before it of type button, nor the next one.
    (click (css "#clear"))
    (press (css "#first-t") "Enter")
    (expect-text (css "#log") "first-a.click first.submit")
    ; A button outside the form, by its form attribute.
    (click (css "#clear"))
    (press (css "#outer-t") "Enter")
    (expect-text (css "#log") "outer-go.click outer.submit")
    ; A checkbox, a radio button, a range and a date: the default button is clicked, and the
    ; checkbox and the radio button keep their state.
    (click (css "#clear"))
    (press (css "#keys-c") "Enter")
    (expect-text (css "#log") "keys-go.click keys.submit")
    (expect-checked (css "#keys-c") false)
    (click (css "#clear"))
    (press (css "#keys-r") "Enter")
    (expect-text (css "#log") "keys-go.click keys.submit")
    (expect-checked (css "#keys-r") false)
    (click (css "#clear"))
    (press (css "#keys-g") "Enter")
    (expect-text (css "#log") "keys-go.click keys.submit")
    (click (css "#clear"))
    (press (css "#keys-d") "Enter")
    (expect-text (css "#log") "keys-go.click keys.submit")
    ; No submit button: Enter in the checkbox submits nothing, in the only text field it does.
    (click (css "#clear"))
    (press (css "#nobtn-c") "Enter")
    (expect-text (css "#log") "none")
    (press (css "#nobtn-t") "Enter")
    (expect-text (css "#log") "nobtn.submit")
    (expect-law)))
