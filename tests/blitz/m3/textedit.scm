; Converted from tests/blitz/m3/textedit.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: editing keys in a text field on a real Blitz
; document (forms.roc, the #email field, which the model does not rewrite): caret moves,
; selection with Shift, select all, Backspace and Delete, Home and End, a paste. Every edit is
; one `input` with the whole value.
(test "Blitz m3/textedit"
  (setup
    (app "tests/blitz/m3/forms.roc")
    (hosts blitz))
  (steps
    (only blitz
      (host type "#email" "hello world")
      (host expect selection "#email" 11 11))
    (press "Home")
    (only blitz (host expect selection "#email" 0 0))
    (press "Shift+ArrowRight")
    (press "Shift+ArrowRight")
    (press "Shift+ArrowRight")
    (press "Shift+ArrowRight")
    (press "Shift+ArrowRight")
    (only blitz
      (host expect selection "#email" 0 5)
      (host type "#email" "HELLO"))
    (expect-value (css "#email") "HELLO world")
    (press "End")
    (press "Shift+ArrowLeft")
    (press "Shift+ArrowLeft")
    (press "Shift+ArrowLeft")
    (press "Shift+ArrowLeft")
    (press "Shift+ArrowLeft")
    (press "Backspace")
    (expect-value (css "#email") "HELLO ")
    (press "ArrowLeft")
    (press "ArrowLeft")
    (press "ArrowLeft")
    (press "Delete")
    (expect-value (css "#email") "HELO ")
    (only blitz (host expect selection "#email" 3 3))
    (press "Control+a")
    (only blitz
      (host expect selection "#email" 0 5)
      (host paste "ann@x.org"))
    (expect-value (css "#email") "ann@x.org")
    (only blitz (host expect model-has "email: \"ann@x.org\""))
    (press "Control+a")
    (press "Backspace")
    (expect-value (css "#email") "")
    (expect-count (css ".error") 0)
    (expect-law)))
