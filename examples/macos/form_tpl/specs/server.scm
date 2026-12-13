; FM6: a valid submit sends the checked output; a 422 puts the server's text at its field
; (`errors[].path`) and the form is editable again; editing the field drops that text; the next
; submit is answered 201 and the form says it is saved. While the request runs the form is
; `Sending`, so Save is disabled (no second send).
(test "Form: a 422 answer, then a saved form"
  (setup
    (app "examples/macos/form_tpl/app.roc" macos))
  (steps
    (fill (label "Name") "Ann")
    (fill (label "Email") "ann@example.com")
    (select-option (label "Plan") "Pro")
    (check (label "Agree"))
    (submit (css "form"))
    (expect-pending-effects 1)
    (expect-visible (text "Saving..."))
    (expect-disabled (role button :name "Save") true)
    (stub-http "taken" :url "https://example.com/api/signup" :status 422 :body "{\"errors\":[{\"path\":\"email\",\"message\":\"Already registered\"}]}")
    (run-effect 1)
    (expect-pending-effects 0)
    (expect-visible (text "Already registered"))
    (expect-absent (text "Saving..."))
    (expect-disabled (role button :name "Save") false)
    (fill (label "Email") "ann@example.org")
    (expect-absent (text "Already registered"))
    (submit (css "form"))
    (expect-pending-effects 1)
    (stub-http "created" :url "https://example.com/api/signup" :status 201 :body "")
    (run-effect 2)
    (expect-pending-effects 0)
    (expect-visible (text "Saved"))
    (expect-law)))
