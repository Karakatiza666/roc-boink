; `Dvui.wrap(Clip)` on a text area, and the layout that a long text keeps between frames
; (tests/dvui/apps/textarea.roc). The caret moves by the lines on the screen, so the place of a
; typed letter tells how the area broke the text.
(test "DVUI scripts/textarea"
  (setup
    (app "tests/dvui/apps/textarea.roc" dvui)
    (hosts dvui-walk))
  (steps
    ; Whole lines: Down goes from line 0 to line 1.
    (click (css "#long"))
    (press (css "#code") "Control+Home")
    (press "ArrowDown")
    (press "x")
    (expect-text (css "#result") "614 bytes, line 1 byte 0")
    ; Broken lines: Down stays in line 0.
    (click (css "#long"))
    (press (css "#notes") "Control+Home")
    (press "ArrowDown")
    (press "Home")
    (press "x")
    (expect-text (css "#line") "line 0")
    ; 50 KB: edits at the top, in the middle after a jump, and at the end.
    (click (css "#file"))
    (press (css "#code") "Control+Home")
    (only dvui-walk (host expect cached_entries))
    (press "ArrowDown")
    (press "ArrowDown")
    (press "End")
    (press "x")
    (expect-text (css "#result") "50001 bytes, line 2 byte 39")
    (press "Backspace")
    (expect-text (css "#result") "no edit")
    ; The app puts two lines before the text: the caret stays in its line.
    (click (css "#prefix"))
    (press (css "#code") "ArrowDown")
    (press "x")
    (expect-text (css "#result") "50009 bytes, line 5 byte 39")
    (press "Control+End")
    (press "Backspace")
    (press "Backspace")
    (only dvui-walk (host bench_key "y" 50))
    (only dvui-walk (host expect key_us 16000))
    (expect-law)))
