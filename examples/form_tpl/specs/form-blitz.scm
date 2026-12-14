; The form of examples/form_tpl (FM4) on the Blitz host, whose task layer answers a request by its
; `route` (METHOD, URL, status, body; the first route that matches answers, so the one POST
; route here is the 422 and the 201 is form.scm's). Same session as form.scm: a field shows its
; issue once it is visited; an invalid submit bumps `focus` and moves the focus to the first invalid
; field (the form's focus effect, which the host applies after the task, MR3); the async name
; check runs after the debounce (`advance 300`); a 422 puts the server's text at the email and a
; row's index pointer at the row with that key; editing a field drops what the server said about
; it; a save sends the draft with no check.
(test "Form on Blitz: invalid submit, async check, 422 with a row pointer, save draft"
  (setup
    (app "examples/form_tpl/app.roc")
    (seed 0)
    (hosts blitz))
  (steps
    (only blitz
      (host route GET "/api/names/ann" 200 "ann")
      (host route GET "/api/names/dora" 404 "")
      (host route POST "/api/signup" 422 "{\"errors\":[{\"path\":\"email\",\"message\":\"already registered\"},{\"pointer\":\"#/rows/0/label\",\"detail\":\"not allowed\"}]}")
      (host route PUT "/api/drafts" 200 "saved"))
    (expect-text (css "#state") "editing")
    (expect-text (css "#name-msg") "")
    (fill (css "#name") "a")
    (expect-text (css "#name-msg") "")
    (blur (css "#name"))
    (expect-text (css "#name-msg") "At least 2 characters")
    (click (css "#save"))
    (expect-text (css "#email-msg") "Not an email address")
    (expect-text (css "#agree-msg") "Required")
    (expect-text (css "#counts") "submits 1 focus 1")
    (expect-focused (css "#name"))
    (fill (css "#name") "ann")
    (advance 300)
    (expect-text (css "#name-msg") "That name is taken")
    (fill (css "#name") "dora")
    (advance 300)
    (expect-text (css "#name-msg") "")
    (fill (css "#email") "dora@example.com")
    (check (css "#agree"))
    (click (css "#add"))
    (fill (css "#row-r1") "bad")
    (click (css "#save"))
    (expect-text (css "#email-msg") "already registered")
    (expect-text (css "#row-r1-msg") "not allowed")
    (expect-text (css "#state") "editing")
    (fill (css "#email") "dora@example.org")
    (expect-text (css "#email-msg") "")
    (expect-text (css "#row-r1-msg") "not allowed")
    (click (css "#draft"))
    (expect-text (css "#state") "sent")
    (expect-text (css "#row-r1-msg") "")
    (expect-law)))
