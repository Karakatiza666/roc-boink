; FM6: an invalid submit sends nothing and shows the issues of every field (the submit touches
; the whole form); before it a text field shows no message, however it was edited (a text field is
; touched by the submit; its blur comes with FM11); a checkbox is touched when it changes.
(test "Form: an invalid submit"
  (setup
    (app "examples/macos/form_tpl/app.roc" macos))
  (steps
    (fill (label "Name") "A")
    (expect-absent (text "At least 2 characters"))
    (check (label "Agree"))
    (expect-absent (text "Required"))
    (uncheck (label "Agree"))
    (expect-visible (text "Required"))
    (submit (css "form"))
    (expect-pending-effects 0)
    (expect-visible (text "At least 2 characters"))
    (expect-visible (text "Not an email address"))
    (fill (label "Name") "Ann")
    (expect-absent (text "At least 2 characters"))
    (fill (label "Name") "root")
    (expect-visible (text "That name is reserved"))
    (expect-law)))
