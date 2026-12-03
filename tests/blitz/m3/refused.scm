; A controlled field shows the model's value again after the update that answers an edit of it
; (tests/blitz/m3/fields.roc): a text its handler refuses does not stay, the caret where it
; was before the refused key; the same for a field with only `change`, a checkbox with `change`
; or `click` and a group of radios. Only a handler of the field itself answers its edit (rule B):
; a textarea whose handler is on an element around it keeps what the user did, as do a field
; with no value hole, a field with no handler for the event and a checkbox with no checked hole.
; While a field composes (an IME preedit) nothing is written to it: a write of the model shows
; when the composition ends.
(test "Blitz m3/refused"
  (setup
    (app "tests/blitz/m3/fields.roc")
    (hosts blitz))
  (steps
    ; An input: "abx" is refused, also in the middle of the text.
    (only blitz (host type "#no" "ab"))
    (expect-value (css "#no") "ab")
    (only blitz (host type "#no" "x"))
    (expect-value (css "#no") "ab")
    (expect-text (css "#model") "|||ab||3")
    (only blitz (host expect selection "#no" 2 2))
    (press "ArrowLeft")
    (only blitz
      (host expect selection "#no" 1 1)
      (host type "#no" "x")
      (host expect selection "#no" 1 1)
      (host type "#no" "y")
      (host expect selection "#no" 2 2))
    (expect-value (css "#no") "ayb")
    ; A refused paste.
    (only blitz (host clipboard "PxQ"))
    (press "Control+v")
    (expect-value (css "#no") "ayb")
    (only blitz (host expect selection "#no" 2 2))
    ; A textarea whose handler is on the element around it: the model does not take the x, the
    ; field keeps it.
    (only blitz (host type "#keep" "q"))
    (expect-value (css "#keep") "q")
    (only blitz (host type "#keep" "x"))
    (expect-value (css "#keep") "qx")
    (press "Backspace")
    (expect-value (css "#keep") "q")
    (expect-text (css "#model") "|||ayb|q|6")
    ; Only `change` answers: typing stays until Enter.
    (only blitz (host type "#late" "ax"))
    (expect-value (css "#late") "ax")
    (press "Enter")
    (expect-value (css "#late") "")
    (only blitz (host type "#late" "ab"))
    (press "Enter")
    (expect-value (css "#late") "ab")
    (expect-text (css "#rest") "ab||r1")
    ; No value hole: what was typed stays.
    (only blitz (host type "#free" "free"))
    (expect-value (css "#free") "free")
    ; IME: the preedit stays while it composes, the refused commit does not.
    (focus (css "#no"))
    (only blitz
      (ime preedit "x" 1)
      (host expect selection "#no" 3 3)
      (ime commit "x"))
    (expect-value (css "#no") "ayb")
    ; A write while it composes: the preedit goes on, the model's text shows at its end.
    (only blitz
      (host type "#in" "ab")
      (ime preedit "日" 3))
    (press "F2")
    (only blitz
      (host expect selection "#in" 3 3)
      (ime preedit "" 0))
    (expect-value (css "#in") "EXT")
    (expect-text (css "#model") "EXT|EXT||ayb|q|7")
    (only blitz (ime preedit "日" 3))
    (press "F3")
    (only blitz
      (host expect selection "#in" 4 4)
      (ime commit "日"))
    (expect-value (css "#in") "EXT日")
    (expect-text (css "#model") "EXT日|EXT||ayb|q|7")
    (expect-law)
    ; A checkbox (change, click) and radios: unlocked they follow, locked they keep the model's.
    (click (css "#box"))
    (click (css "#box2"))
    (click (css "#r2"))
    (expect-checked (css "#box") true)
    (expect-checked (css "#box2") true)
    (expect-checked (css "#r1") false)
    (expect-checked (css "#r2") true)
    (press "F8")
    (only blitz (host expect model-has "locked: True"))
    (click (css "#box"))
    (expect-checked (css "#box") true)
    (click (css "#box2"))
    (expect-checked (css "#box2") true)
    (click (css "#r3"))
    (expect-checked (css "#r3") false)
    (expect-checked (css "#r2") true)
    (press "Space")
    (expect-checked (css "#r3") false)
    (expect-checked (css "#r2") true)
    (click (css "#box3"))
    (expect-checked (css "#box3") true)
    (only blitz
      (host expect model-has "box: True")
      (host expect model-has "box2: True")
      (host expect model-has "pick: \"r2\""))
    (expect-law)))
