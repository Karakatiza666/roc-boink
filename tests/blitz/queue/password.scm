; Blitz patch 0073: a password field showed its characters. It paints one bullet for each, its
; value stays the text, nothing copies it, its words are not told apart, and the
; accessibility tree has the password role and bullets.
(test "Blitz queue/password"
  (setup
    (app "tests/blitz/queue/password.roc")
    (hosts blitz))
  (steps
    (size 340 240)
    ; As high as a text field, to half a pixel
    (expect-rect (css "#narrow") 8 2 306 25.2)
    (expect-rect (css "#wide") 8 34.2 306 25.2)
    (expect-rect (css "#plain") 8 66.4 306 25.2)
    (only blitz (host expect pixels "tests/blitz/queue/goldens/password.png" 32 1))
    (expect-value (css "#narrow") "iiiiiiiiiiiiiiiiiiii")
    (only blitz
      (host expect a11y-value "#wide" "PasswordInput" "••••••••••••••••••••")
      (host expect a11y-lacks "WW")
      (host expect a11y-lacks "hunter2"))
    ; A click lands between the same two characters in both, whatever their widths.
    (click (css "#narrow"))
    ; The input method is told that the focused field is a password.
    (only blitz
      (host expect ime on)
      (host expect ime-purpose password)
      (host focus "#plain")
      (host expect ime-purpose normal))
    (click (css "#narrow"))
    (only blitz (host expect selection "#narrow" 16 16))
    (click (css "#wide"))
    (only blitz (host expect selection "#wide" 16 16))
    ; Nothing copies or cuts.
    (only blitz (host clipboard "before"))
    (press "Control+a")
    (press "Control+c")
    (press "Control+x")
    (only blitz
      (host expect clipboard "before")
      (host expect selection "#wide" 0 20))
    (expect-value (css "#wide") "WWWWWWWWWWWWWWWWWWWW")
    ; Typed text is the value; a word key goes to an end of the text.
    (press "Delete")
    (only blitz (host type "#wide" "one two three"))
    (expect-value (css "#wide") "one two three")
    (press "Control+ArrowLeft")
    (only blitz (host expect selection "#wide" 0 0))
    (press "Control+ArrowRight")
    (only blitz (host expect selection "#wide" 13 13))
    (press "Control+Shift+ArrowLeft")
    (only blitz (host expect selection "#wide" 0 13))
    (press "End")
    (press "Control+Backspace")
    (expect-value (css "#wide") "")
    (only blitz (host type "#wide" "one two"))
    (press "Home")
    (press "Control+Delete")
    (expect-value (css "#wide") "")
    (only blitz (host type "#wide" "one two"))
    (only blitz
      (host dblclick "#wide")
      (host expect selection "#wide" 0 7))
    ; A long value scrolls to its caret, and an input method's preedit is bullets too.
    (press "End")
    (only blitz
      (host type "#wide" " and a long tail that does not fit in the field at all")
      (ime enable)
      (ime preedit "にほん" 9)
      (host expect composing "#wide" true)
      (host expect a11y-lacks "にほん")
      (host expect pixels "tests/blitz/queue/goldens/password-preedit.png" 32 1)
      (ime preedit "" 0)
      (ime disable))
    ; A change of `type` shows the text, and masks it again.
    (click (css "#show"))
    (only blitz
      (host expect a11y-value "#toggled" "TextInput" "hunter2")
      (host expect pixels "tests/blitz/queue/goldens/password-shown.png" 32 1))
    (click (css "#show"))
    (only blitz
      (host expect a11y-value "#toggled" "PasswordInput" "•••••••")
      (host expect a11y-lacks "hunter2")
      (host expect pixels "tests/blitz/queue/goldens/password-hidden.png" 32 1))
    ; A change of `type` while the field has the focus changes the purpose.
    (only blitz
      (host focus "#reveal")
      (host expect ime-purpose password))
    (press "Enter")
    (only blitz (host expect ime-purpose normal))
    (press "Enter")
    (only blitz (host expect ime-purpose password))
    (expect-law)))
