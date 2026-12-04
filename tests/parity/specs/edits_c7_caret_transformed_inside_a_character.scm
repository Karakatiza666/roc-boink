; JF1 (behavior text, rules S4 and S5): after a transform, the caret keeps its distance from the
; end of the text, but never falls inside a character. "!" typed before "ab" leaves the caret 2
; from the end; the handler makes the text "😀b", where 2 from the end is inside the emoji (two
; UTF-16 units on the web), so the caret goes to the emoji's start. At the end, the caret is 2
; characters in. On the web and Blitz runners.
(test "edits c7-caret-transformed-inside-a-character"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#emo" "ab"))
    (expect-value (css "#emo") "ab")
    (press "Home")
    (only web blitz (host type "#emo" "!"))
    (expect-value (css "#emo") "😀b")
    (only web blitz (host expect selection "#emo" 0 0))
    (press "End")
    (only web blitz (host expect selection "#emo" 2 2))
    ; Typing into the field again after another one had the focus goes on at the end.
    (only web blitz (host type "#no" "q"))
    (only web blitz (host type "#emo" "z"))
    (expect-value (css "#emo") "😀bz")))
