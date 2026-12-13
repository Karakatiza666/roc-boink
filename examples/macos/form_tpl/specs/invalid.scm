; FM6, FM11: a text field shows no message however it was edited until it stops editing (its
; `blur` touches it); a checkbox is touched when it changes; an invalid field has `invalid` (the
; error ring and the state for VoiceOver); an invalid submit sends nothing, shows the issues of
; every field (the submit touches the whole form) and moves the focus to the first invalid field.
(test "Form: an invalid submit"
  (setup
    (app "examples/macos/form_tpl/app.roc" macos))
  (steps
    (fill (label "Name") "A")
    (expect-absent (text "At least 2 characters"))
    (expect-attr (label "Name") "invalid" "false")
    (focus (label "Email"))
    (expect-visible (text "At least 2 characters"))
    (expect-attr (label "Name") "invalid" "true")
    (check (label "Agree"))
    (expect-absent (text "Required"))
    (uncheck (label "Agree"))
    (expect-visible (text "Required"))
    (expect-attr (label "Agree") "invalid" "true")
    (submit (css "form"))
    (expect-pending-effects 0)
    (expect-visible (text "At least 2 characters"))
    (expect-visible (text "Not an email address"))
    (expect-focused (label "Name"))
    (fill (label "Name") "Ann")
    (expect-absent (text "At least 2 characters"))
    (expect-attr (label "Name") "invalid" "false")
    (fill (label "Name") "root")
    (expect-visible (text "That name is reserved"))
    (expect-law)))
