; A composition canceled over a selection while a model write is held (Blitz patch 0059: the
; cancel left the text without the selection, so it is an edit with its `input` event). The
; field's own handler keeps "a", the text without the selection, and that answer replaces the
; held "EXT", which never shows. It is not the case where a held value joins the composition's
; undo step: the held value is dropped, and the handler's answer joins the step, so one Ctrl+Z
; gives back the text from before the composition with its selection, as the history records it
; (both ends, the focus end not kept). Pins what happens today; a known limit, RECIPES recipe 5.
(test "i9-write-while-composing-canceled-over-a-selection"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (press "Shift+ArrowLeft")
    (only blitz (ime preedit "日" 3))
    (press "F2")
    (only blitz (ime preedit "" 0))
    (expect-value (css "#no") "a")
    (only blitz (host expect selection "#no" 1 1))
    (press "Control+z")
    (expect-value (css "#no") "ab")
    (only blitz (host expect selection "#no" 1 2))))
