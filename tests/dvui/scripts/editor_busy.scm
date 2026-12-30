; Typing in a code editor while the app changes the text (tests/dvui/apps/editor_busy.roc puts a
; `.` at the start of the text at each edit).
(test "DVUI scripts/editor_busy"
  (setup
    (app "tests/dvui/apps/editor_busy.roc" dvui)
    (hosts dvui-walk))
  (steps
    ; An offset of the app inside of a character means its start: 1 and 4 select the `é`.
    (click (css "#inside"))
    (press (css "#src") "Z")
    (expect-text (css "#text") ".Z😀 two")
    (press "Control+End")
    ; Letters of one frame are one edit. The caret stays behind them.
    (only dvui-walk (host burst "=a" "=b"))
    (expect-text (css "#text") "..Z😀 twoab")
    ; Keys after an arrow key in the same frame go to where the arrow key put the caret.
    (only dvui-walk (host burst "=c" "left" "=d" "left" "left" "=e" "=f"))
    (expect-text (css "#text") ".....Z😀 twoaefbdc")
    ; The app does not take a `#`: the editor has the app's text again, the caret where it was.
    (only dvui-walk (host burst "=#"))
    (expect-text (css "#text") ".....Z😀 twoaefbdc")
    (press "g")
    (expect-text (css "#text") "......Z😀 twoaefgbdc")
    ; Text that an IME composes is not an edit until it is done.
    (press "End")
    (only dvui-walk (host compose "に"))
    (expect-text (css "#text") "......Z😀 twoaefgbdc")
    (only dvui-walk (host burst "=日"))
    (expect-text (css "#text") ".......Z😀 twoaefgbdc日")
    ; An offset past the end means the end.
    (click (css "#past"))
    (press (css "#src") "x")
    (expect-text (css "#text") "........Z😀 twoaefgbdc日x")
    (expect-law)))
