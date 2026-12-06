; M7: the text-entry rule of the window shortcuts (Shortcuts.swift `hearKey`; the Linux test
; host's `hearKey`). A shortcut with no Command and no Control key does not match while a text
; field or a text area has the focus, so the field keeps its keys; a Command chord matches
; there too. `J` alone counts on the first line, Command-J (`Primary+j`, row KE0) on the
; second. The draft field is the first view that Tab reaches, so it has the focus at the start.
(test "focus: plain keys stay in a text field"
  (setup
    (app "examples/macos/focus_tpl/app.roc" macos))
  (steps
    (expect-focused (label "Draft"))
    (press "j")
    (expect-visible (text "J 0"))
    (press "Primary+j")
    (expect-visible (text "Command-J 1"))
    (focus (label "Memo"))
    (expect-focused (label "Memo"))
    (press "j")
    (expect-visible (text "J 0"))
    (press "Primary+j")
    (expect-visible (text "Command-J 2"))
    (blur (label "Memo"))
    (press "j")
    (expect-visible (text "J 1"))
    (press "Primary+j")
    (expect-visible (text "Command-J 3"))
    (focus (label "Note 2"))
    (expect-focused (label "Note 2"))
    (press "j")
    (expect-visible (text "J 1"))
    (press "Meta+j")
    (expect-visible (text "Command-J 4"))
    (blur (label "Note 2"))
    (press "j")
    (press "j")
    (expect-visible (text "J 3"))
    (expect-law)))
