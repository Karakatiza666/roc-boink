; A text entry keeps a value of more than 10000 bytes, the limit DVUI's entry has when it gets
; none (tests/dvui/apps/longtext.roc): after the user's edit, the `input` event sends the whole
; text. A value the app sets, typing and pasting past the old limit, multi-byte characters
; around it, the caret after a splice, and `maxlength`.
(test "DVUI scripts/longtext"
  (setup
    (app "tests/dvui/apps/longtext.roc" dvui)
    (hosts dvui-walk))
  (steps
    ; A spliced value leaves the caret at the start: Delete takes its first byte only.
    (click (css "#ascii"))
    (press (css "#name") "Delete")
    (expect-text (css "#result") "exact")
    (click (css "#utf8"))
    (press (css "#name") "Home")
    (press "x")
    (expect-text (css "#result") "exact")
    (click (css "#lines"))
    (press (css "#notes") "Control+End")
    (press "x")
    (expect-text (css "#result") "exact")
    ; Typing from 9998 bytes past 10000.
    (click (css "#near"))
    (press (css "#name") "End")
    (press "b")
    (press "c")
    (press "d")
    (expect-text (css "#result") "exact")
    ; Copy a long entry and paste it into an empty one.
    (click (css "#copied"))
    (press (css "#name") "Control+a")
    (press "Control+c")
    (press (css "#other") "Control+v")
    (expect-text (css "#result") "exact")
    ; The caret at the end of a long text stays at the end when the app adds a prefix.
    (click (css "#ascii"))
    (press (css "#name") "End")
    (click (css "#prefix"))
    (press (css "#name") "z")
    (expect-text (css "#result") "exact")
    ; `maxlength` past the old limit: one character fits, the next does not.
    (click (css "#full"))
    (press (css "#capped") "End")
    (press "b")
    (expect-text (css "#result") "exact")
    (press "c")
    (expect-text (css "#result") "exact")
    (expect-law)))
