; `secure` and `autofill` of a `text-field`: the model holds the typed text, the Show password box
; swaps the second field between hidden and shown, and the text stays.
(test "Controls: secure fields"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-attr (label "User") "autofill" "username")
    (expect-attr (label "Password") "secure" "")
    (expect-attr (label "Password") "autofill" "password")
    (expect-attr (label "New password") "secure" "true")
    (expect-attr (label "New password") "autofill" "new-password")
    (fill (label "User") "ann")
    (fill (label "Password") "hunter2")
    (fill (label "New password") "correct horse")
    (expect-visible (text "User is ann"))
    (expect-visible (text "Password is hunter2"))
    (expect-visible (text "New password is correct horse"))
    (focus (label "New password"))
    (check (label "Show password"))
    (expect-attr (label "New password") "secure" "false")
    ; The swapped field keeps the keyboard focus.
    (expect-focused (label "New password"))
    (expect-value (label "New password") "correct horse")
    (fill (label "New password") "battery staple")
    (expect-visible (text "New password is battery staple"))
    (uncheck (label "Show password"))
    (expect-attr (label "New password") "secure" "true")
    (expect-focused (label "New password"))
    (expect-visible (text "New password is battery staple"))
    (expect-law)))
