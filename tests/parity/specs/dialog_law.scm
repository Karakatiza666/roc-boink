; The render law leaves out the `open` of a `details` only (details.scm): a dialog's `open` is
; still compared. The dialog's `<form method="dialog">` closes it in the browser, which removes
; `open`, and the view still has it, so the law fails. Web only: `expect-law-fail` is a web step.
(test "details: the law still compares a dialog's open"
  (setup
    (app "tests/parity/details/app.roc")
    (hosts web))
  (steps
    (expect-law)
    (click (css "#close-dlg"))
    (expect-no-attr (css "#dlg") "open")
    ; The law is checked at the next update.
    (click (css "#guard"))
    (expect-law-fail "render <dialog id=\"dlg\" open=\"\">, live DOM <dialog id=\"dlg\">")))
