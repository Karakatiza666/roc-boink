; `Frame.tell!` on tests/spec/frame_tell: a text of the page is in the mail of the next turn, and
; it wakes a loop that is `Idle`. Two texts of one handler, one of them empty, keep their order.
(test "frame tell: texts of the page wake the loop and arrive in order"
  (setup
    (app "tests/spec/frame_tell/app.roc")
    (app "tests/spec/frame_tell/app_dvui.roc" dvui)
    (hosts web dvui blitz))
  (steps
    (only dvui (host sim))
    (advance 16)
    (only web (wait 10))
    (expect-text (css "#heard") "heard .")
    (click (css "#one"))
    (advance 16)
    (only web (wait 10))
    (advance 16)
    (only web (wait 10))
    (expect-text (css "#heard") "heard left.")
    (click (css "#two"))
    (advance 16)
    (only web (wait 10))
    (advance 16)
    (only web (wait 10))
    (expect-text (css "#heard") "heard left||é b.")
    ; a text is given once
    (advance 100)
    (only web (wait 10))
    (expect-text (css "#heard") "heard left||é b.")))
