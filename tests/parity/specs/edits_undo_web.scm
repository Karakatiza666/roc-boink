; JF1, rule U-W1 of the behavior text (section 7): on the web, Ctrl+Z and Ctrl+Shift+Z are edits
; as any other (`input` with inputType historyUndo and historyRedo, Input Events): the field's
; own handler gets the text, and the model follows it. The browser keeps the history; with no
; script write of the field in between, its steps are the user's. Web only: on Blitz the
; history is ours (tests/blitz/edits/u*.scm). It passes on the base: it pins what the web
; promises about undo, so that JF1's write-back does not take it away.
(test "edits undo-web"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web)
    (bare))
  (steps
    (only web (host type "#no" "ab"))
    (expect-text (css "#m") "ab||||||||||")
    (press "Control+z")
    (expect-value (css "#no") "")
    (expect-text (css "#m") "||||||||||")
    (press "Control+Shift+Z")
    (expect-value (css "#no") "ab")
    (expect-text (css "#m") "ab||||||||||")
    (expect-law)))
