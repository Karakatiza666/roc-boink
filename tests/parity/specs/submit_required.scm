; KB9 (docs/BOINK_CONSOLIDATE.md): a `required` field that is empty blocks a submit, by Enter
; and by a click, on the web and Blitz runners with the same lines (Blitz patch 0058). The click
; of the button still runs; the submit does not, and the first such control in tree order takes
; the focus. Chromium also shows a message there, Blitz shows none (docs/RECIPES.md recipe 5).
; A required text field must not be empty, a required checkbox must be checked, a radio group
; with a required button must have a checked one. The form's `novalidate` and a button's
; `formnovalidate` skip the check. `#log` holds `ID.click` for a button and `ID.submit` for a
; form.
(test "KB9 a required field blocks a submit"
  (setup
    (app "tests/parity/submit/app.roc")
    (hosts web blitz))
  (steps
    ; By Enter: the default button is clicked, the form is not submitted.
    (press (css "#req-name") "Enter")
    (expect-text (css "#log") "req-go.click")
    (expect-focused (css "#req-name"))
    ; By a click: the focus goes to the empty field.
    (click (css "#clear"))
    (click (css "#req-go"))
    (expect-text (css "#log") "req-go.click")
    (expect-focused (css "#req-name"))
    ; The checkbox is not checked.
    (click (css "#clear"))
    (fill (css "#req-name") "ada")
    (click (css "#req-go"))
    (expect-text (css "#log") "req-go.click")
    (expect-focused (css "#req-agree"))
    ; No radio button of the group is checked.
    (click (css "#clear"))
    (check (css "#req-agree"))
    (click (css "#req-go"))
    (expect-text (css "#log") "req-go.click")
    (expect-focused (css "#req-r1"))
    ; The other button of the group is checked: submitted, by a click and by Enter.
    (click (css "#clear"))
    (check (css "#req-r2"))
    (click (css "#req-go"))
    (expect-text (css "#log") "req-go.click req.submit")
    (click (css "#clear"))
    (press (css "#req-name") "Enter")
    (expect-text (css "#log") "req-go.click req.submit")
    ; Empty again: blocked again.
    (click (css "#clear"))
    (fill (css "#req-name") "")
    (press (css "#req-name") "Enter")
    (expect-text (css "#log") "req-go.click")
    ; The form's novalidate.
    (click (css "#clear"))
    (press (css "#nov-t") "Enter")
    (expect-text (css "#log") "nov-go.click nov.submit")
    ; A button's formnovalidate.
    (click (css "#clear"))
    (click (css "#fnv-go"))
    (expect-text (css "#log") "fnv-go.click")
    (expect-focused (css "#fnv-t"))
    (click (css "#clear"))
    (click (css "#fnv-skip"))
    (expect-text (css "#log") "fnv-skip.click fnv.submit")
    (expect-law)))
