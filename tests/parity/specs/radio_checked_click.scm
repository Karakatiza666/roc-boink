; RC1 (docs/BOINK_CONSOLIDATE.md): `input` and `change` fire on a radio button only when its
; checkedness changes (HTML 4.10.5.1.16, the radio button's activation behavior; Chromium
; matches). A click on the checked radio button fires `click` alone, whether it was checked
; from the start or by a click; a click on an unchecked one checks it with `click`, `input` and
; `change`. Space on the checked one fires nothing, not even `click` (Chromium:
; `RadioInputType::HandleKeyupEvent`); on an unchecked one it clicks and checks it. A checkbox
; changes on every click, so each click has all three, its `click` handlers after `input` and
; `change` (G4: every handler of one action sees the committed
; value). The arrows move to another radio button
; and check it (radio_keys.scm). Web and Blitz runners with the same lines (Blitz patch 0066;
; before it, Blitz failed at step 4 with `h2.input(true)`).
(test "RC1 a checked radio button clicked again fires no input or change"
  (setup
    (app "tests/parity/radio/app.roc")
    (hosts web blitz))
  (steps
    (expect-text (css "#log") "none")
    (expect-checked (css "#h2") true)
    ; Checked from the start (`h2`): a click is `click` alone, and it stays checked.
    (click (css "#h2"))
    (expect-text (css "#log") "h2.click")
    (expect-checked (css "#h2") true)
    ; An unchecked one: checked, with `input` and `change`; clicked again, `click` alone.
    (click (css "#r1"))
    (expect-text (css "#log") "h2.click r1.input(true) r1.change(true) r1.click")
    (expect-checked (css "#r1") true)
    (click (css "#r1"))
    (expect-text (css "#log") "h2.click r1.input(true) r1.change(true) r1.click r1.click")
    (expect-checked (css "#r1") true)
    ; Space on the checked one: nothing (the log has only the next one's events after).
    (click (css "#clear"))
    (press (css "#r1") "Space")
    (expect-focused (css "#r1"))
    (expect-checked (css "#r1") true)
    (press (css "#r2") "Space")
    (expect-checked (css "#r2") true)
    (expect-checked (css "#r1") false)
    (expect-text (css "#log") "r2.input(true) r2.change(true) r2.click")
    ; A checkbox: each click toggles it, with `input` and `change`.
    (click (css "#clear"))
    (click (css "#cb"))
    (expect-checked (css "#cb") true)
    (click (css "#cb"))
    (expect-checked (css "#cb") false)
    (expect-text (css "#log") "cb.input(true) cb.change(true) cb.click cb.input(false) cb.change(false) cb.click")
    (expect-law)))
