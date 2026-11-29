; Converted from tests/desktop/m3/textsync.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: the DVUI textsync intents
; (tests/dvui/scripts/textsync.scm, the round-2 prototype's 7 checks) on a real Blitz document
; (tests/desktop/m3/forms.roc). 1. A button click gives exactly one `click`; its hole writes
; the count.
(test "Desktop m3/textsync"
  (setup
    (app "tests/desktop/m3/forms.roc")
    (hosts desktop))
  (steps
    (click (css "#inc"))
    (expect-text (css "#count") "count 1")
    ; 2. Typing: one `input` per key with the whole text; the model upper-cases it, the field
    ; follows the model (the editor keeps its caret when it already holds the value).
    (only desktop (host type "#name" "hello"))
    (expect-value (css "#name") "HELLO")
    (expect-attr (css "#name") "value" "HELLO")
    (expect-text (css "#greet") "hello HELLO")
    (expect-focused (css "#name"))
    (only desktop (host expect selection "#name" 5 5))
    ; 3. The caret survives model rewrites: two Lefts put it before "LO"; x and y land there.
    ; A caret that jumped to the end would give HELLOXY.
    (press "ArrowLeft")
    (press "ArrowLeft")
    (only desktop
      (host expect selection "#name" 3 3)
      (host type "#name" "x"))
    (expect-value (css "#name") "HELXLO")
    (only desktop
      (host expect selection "#name" 4 4)
      (host type "#name" "y"))
    (expect-value (css "#name") "HELXYLO")
    (expect-text (css "#greet") "hello HELXYLO")
    ; A rewrite to what the field already holds leaves it alone.
    (only desktop (host type "#name" "1"))
    (expect-value (css "#name") "HELXY1LO")
    ; 4. Enter: the form's `submit`; the model clears the draft, the field follows.
    (press "Enter")
    (expect-text (css "#submitted") "HELXY1LO")
    (expect-value (css "#name") "")
    ; 5. The checkbox: Blitz toggles its own state, the model owns `checked`.
    (only desktop (host toggle "#agree"))
    (expect-checked (css "#agree") true)
    (only desktop
      (host expect model-has "agree: True")
      (host toggle "#agree"))
    (expect-checked (css "#agree") false)
    (expect-text (css "#log") "agree true|agree false")
    ; 6. A button inside a clickable row: the click bubbles from the button to the row (DOM
    ; order: the button's handler, then the row's); the row's own area fires the row only.
    (click (css "#inner"))
    (expect-text (css "#clicks") "row 1 inner 1")
    (click (css "#card"))
    (expect-text (css "#clicks") "row 2 inner 1")
    ; 7. A disabled button gets no click (Blitz patch 0022; tests/desktop/queue/disabled.scm).
    (only desktop (host pointer "#off" "0.5" "0.5"))
    (expect-text (css "#count") "count 1")
    (expect-law)))
