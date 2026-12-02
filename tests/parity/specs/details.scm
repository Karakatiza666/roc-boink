; KB1, the summary half, and the render law's rule for `details` (docs/BOINK_CONSOLIDATE.md
; KB1; docs/BOINK_SPECS.md 6.5). Enter and Space on the details' first summary click it, as a
; click does (Chromium 156; Blitz patch 0055): the summary's click handler runs and the details
; toggles `open`. The user owns `open`, as a checkbox's checked state, so the law does not
; compare it, and it holds after each toggle and the re-render that follows. Shift keeps the
; click, Ctrl does not; a key subscription that prevents the keys stops it. Another summary
; and a summary outside a details do nothing. A dialog's `open` is still compared:
; dialog_law.scm (web). Held keys, the first summary as a later child: blitz-tests
; `summary_keyboard`.
(test "details: Enter, Space and a click toggle the first summary; the law skips its open"
  (setup
    (app "tests/parity/details/app.roc")
    (hosts web blitz))
  (steps
    (expect-no-attr (css "#d") "open")
    (press (css "#s") "Enter")
    (expect-attr (css "#d") "open" "")
    (expect-text (css "#clicks") "clicks 1")
    (expect-law)
    (press "Space")
    (expect-no-attr (css "#d") "open")
    (expect-text (css "#clicks") "clicks 2")
    (expect-law)
    (click (css "#s"))
    (expect-attr (css "#d") "open" "")
    (expect-text (css "#clicks") "clicks 3")
    (expect-law)
    (press (css "#s") "Shift+Enter")
    (expect-no-attr (css "#d") "open")
    (press "Control+Enter")
    (press "a")
    (expect-no-attr (css "#d") "open")
    (expect-text (css "#clicks") "clicks 4")
    ; A key subscription that prevents Enter and Space: no click, no toggle.
    (click (css "#guard"))
    (expect-text (css "#guard") "keys are prevented")
    (press (css "#s") "Enter")
    (expect-text (css "#said") "prevented")
    (press "Space")
    (expect-no-attr (css "#d") "open")
    (expect-text (css "#clicks") "clicks 4")
    (click (css "#guard"))
    ; Another summary of an open details, and a summary outside a details.
    (press (css "#second") "Enter")
    (press (css "#second") "Space")
    (click (css "#second"))
    (expect-attr (css "#o") "open" "")
    (press (css "#outside") "Enter")
    (click (css "#outside"))
    (expect-no-attr (css "#d") "open")
    (expect-text (css "#clicks") "clicks 4")
    (expect-law)))
