; DF3 (docs/BOINK_CONSOLIDATE.md): `<input type=range>`, with Chromium as the reference, on the
; web and Blitz runners with the same lines (Blitz patch 0063). The value is the `value`
; attribute sanitized: the middle with none, clamped, on a step. ArrowRight and ArrowUp add the
; step, ArrowLeft and ArrowDown take it away, Page Up and Page Down a tenth of the range (at least
; the step), Home and End the ends, a hundredth of the range with `step=any`; each change an
; `input`, then a `change`. A press on the track moves the thumb there and focuses the range; a
; drag gives an `input` per change and one `change` at the release. A disabled range takes no
; focus and no pointer. JFP's `range_use` (ArrowRight from 3 gives 4) is steps 6 and 7, and
; its `range_click` (a click at the centre of 0 to 10 gives 5) steps 22 and 23. The pointer's
; exact mapping, the press on the thumb, rtl, the accessible value and the paint: blitz-tests
; `range_input`.
(test "DF3 range inputs"
  (setup
    (app "tests/parity/range/app.roc")
    (hosts web blitz))
  (steps
    ; The values as HTML sanitizes them.
    (expect-value (css "#vol") "3")
    (expect-value (css "#cs") "5")
    (expect-value (css "#any") "3.7")
    (expect-visible (css "#vol"))
    (expect-text (css "#volm") "3")
    ; The keys, through the model (`#vol`'s value is the model's).
    (press (css "#vol") "ArrowRight")
    (expect-text (css "#volm") "4")
    (expect-value (css "#vol") "4")
    (press "ArrowUp")
    (expect-text (css "#volm") "5")
    (press "ArrowLeft")
    (press "ArrowDown")
    (expect-text (css "#volm") "3")
    (press "PageUp")
    (expect-text (css "#volm") "4")
    (press "PageDown")
    (expect-text (css "#volm") "3")
    (press "End")
    (expect-text (css "#volm") "10")
    (press "Home")
    (expect-text (css "#volm") "0")
    ; A click at the centre of 0 to 10.
    (click (css "#vol"))
    (expect-text (css "#volm") "5")
    (expect-focused (css "#vol"))
    ; Clamped and on a step: 2 to 8, step 3.
    (press (css "#cs") "End")
    (expect-value (css "#cs") "8")
    (expect-text (css "#log") "cs.input(8) cs.change(8)")
    (press "Home")
    (press "ArrowRight")
    (press "PageUp")
    (expect-text (css "#log") "cs.input(8) cs.change(8) cs.input(2) cs.change(2) cs.input(5) cs.change(5) cs.input(8) cs.change(8)")
    ; At the end a key changes nothing and fires nothing.
    (press "ArrowRight")
    (expect-text (css "#log") "cs.input(8) cs.change(8) cs.input(2) cs.change(2) cs.input(5) cs.change(5) cs.input(8) cs.change(8)")
    (click (css "#clear"))
    ; step=any: a hundredth of 0 to 100, then a tenth.
    (press (css "#any") "ArrowRight")
    (press "PageUp")
    (expect-value (css "#any") "14.7")
    (expect-text (css "#log") "any.input(4.7) any.change(4.7) any.input(14.7) any.change(14.7)")
    ; The disabled range is no Tab stop, and a drag over it changes nothing.
    (press "Tab")
    (expect-focused (css "#dr"))
    (click (css "#clear"))
    (only web blitz (drag (css "#disbox") 0.3 0.5 0.9 0.5))
    (expect-value (css "#dis") "3")
    (expect-text (css "#log") "none")
    ; A drag: an input per change, one change at the release.
    (only web blitz (drag (css "#dr") 0.2 0.5 0.9 0.5))
    (expect-value (css "#dr") "10")
    (expect-text (css "#log") "dr.input(2) dr.input(4) dr.input(6) dr.input(8) dr.input(10) dr.change(10)")
    (expect-focused (css "#dr"))
    (expect-law)))
