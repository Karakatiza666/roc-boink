; A text input shows no issue however it was edited until it loses the focus (its `blur` touches
; it); a checkbox is touched when it changes; an invalid field has `invalid` (the error border on
; the walk); an invalid submit sends nothing, shows the issues of every field and moves the focus
; to the first invalid field; the name takes at most 12 characters (`maxlength`).
(test "DVUI form: an invalid submit"
  (setup
    (app "examples/dvui/form/app.roc" dvui)
    (seed 0))
  (steps
    (fill (label "Name") "A")
    (expect-text (css "#name-issue") "")
    (expect-attr (label "Name") "invalid" "false")
    (focus (label "Email"))
    (expect-text (css "#name-issue") "At least 2 characters")
    (expect-attr (label "Name") "invalid" "true")
    (only dvui-walk (host expect styles "examples/dvui/form/specs/invalid.styles"))
    (check (label "Agree"))
    (expect-text (css "#agree-issue") "")
    (uncheck (label "Agree"))
    (expect-text (css "#agree-issue") "Required")
    (expect-attr (label "Agree") "invalid" "true")
    (click (css "#save"))
    (expect-text (css "#status") "")
    (expect-text (css "#name-issue") "At least 2 characters")
    (expect-text (css "#email-issue") "Not an email address")
    (expect-focused (label "Name"))
    (fill (label "Name") "Ann")
    (expect-text (css "#name-issue") "")
    (expect-attr (label "Name") "invalid" "false")
    (fill (label "Name") "Annabel Smithson")
    (expect-attr (label "Name") "value" "Annabel Smit")
    (fill (label "Name") "root")
    (expect-text (css "#name-issue") "That name is reserved")
    (expect-law)))
