; Converted from tests/desktop/queue/disabled.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/disabled"
  (setup
    (app "tests/desktop/queue/shapes.roc")
    (hosts desktop))
  (steps
    (size 400 300)
    ; Desktop work queue Q2 (docs/gpu/blitz-design.md 12): no `click` on a disabled form
    ; control or inside one, as in browsers (Blitz patch 0022; before it Blitz dispatched the
    ; click and the router dropped it). The same markup behaves this way in Chromium.
    ;
    ; The disabled button, its own text, and the card around it: no handler runs.
    (only desktop (host pointer "#off" "0.5" "0.5"))
    (expect-text (css "#log") "")
    (click (css "#off-text"))
    (expect-text (css "#log") "")
    (only desktop (host dblclick "#off"))
    (expect-text (css "#log") "")
    ; A disabled checkbox: no click, no toggle, no change.
    (only desktop (host pointer "#off-check" "0.5" "0.5"))
    (expect-checked (css "#off-check") false)
    (expect-text (css "#log") "")
    ; An enabled button in the same card: its click bubbles to the card.
    (click (css "#on"))
    (expect-text (css "#log") "on|card")
    ; The card itself.
    (only desktop (host pointer "#card" "0.98" "0.5"))
    (expect-text (css "#log") "on|card|card")
    (expect-law)))
