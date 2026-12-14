; The form of examples/form_tpl (FM4) against staged answers, on the web runner (the stubs
; answer in the page, on the test clock; form-blitz.scm is the same form on the Blitz host's
; routes). A field shows its issue once it is visited (blur, or the submit); an invalid submit
; sends nothing; the async name check asks the server once the debounce (300 ms) has passed; a
; valid submit sends the checked output and says "Saved"; a 422 puts the server's text at its
; field, a row's index pointer at the row with that key; a save sends the draft with no check.
(test "Form: invalid submit, async check, 201, 422 with a row pointer, save draft"
  (setup
    (app "examples/form_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#state") "editing")
    (expect-text (css "#name-msg") "")
    (fill (css "#name") "a")
    (expect-text (css "#name-msg") "")
    (blur (css "#name"))
    (expect-text (css "#name-msg") "At least 2 characters")
    ; A name with an issue of its own is not asked of the server.
    (advance 300)
    (expect-request :url "/api/names/a" :method "GET" :count 0)
    ; An invalid submit shows every issue, focuses the first invalid field and sends nothing.
    (click (css "#save"))
    (expect-text (css "#email-msg") "Not an email address")
    (expect-text (css "#agree-msg") "Required")
    (expect-text (css "#counts") "submits 1 focus 1")
    (expect-focused (css "#name"))
    (expect-request :url "/api/signup" :method "POST" :count 0)
    ; The async check: the answer of the server is asked after the debounce, and a 200 says the
    ; name is taken.
    (stub-http "ann" :url "/api/names/ann" :status 200 :body "ann")
    (fill (css "#name") "ann")
    (expect-request :url "/api/names/ann" :method "GET" :count 0)
    (advance 300)
    (expect-request :url "/api/names/ann" :method "GET" :count 1)
    (expect-text (css "#name-msg") "That name is taken")
    (stub-http "dora" :url "/api/names/dora" :status 404 :body "")
    (fill (css "#name") "dora")
    (advance 300)
    (expect-text (css "#name-msg") "")
    ; A valid submit: the output is sent once (a second click while it waits is ignored), the
    ; answer says Saved, and the draft is the initial one.
    (fill (css "#email") "dora@example.com")
    (check (css "#agree"))
    (stub-http "created" :url "/api/signup" :status 201 :body "{}" :after 100)
    (click (css "#save"))
    (click (css "#save"))
    (expect-text (css "#state") "sending")
    (expect-request :url "/api/signup" :method "POST" :header ("content-type" "application/json") :count 1)
    (advance 100)
    (expect-text (css "#outcome") "Saved")
    (expect-text (css "#state") "sent")
    (expect-text (css "#clean") "clean")
    (expect-request :url "/api/signup" :method "POST" :count 1)
    ; The email is edited while a 422 for the old text is on its way: the answer does not come back
    ; to the field.
    (stub-http "slow refusal" :url "/api/signup" :status 422 :body "{\"errors\":[{\"path\":\"email\",\"message\":\"already registered\"}]}" :after 100)
    (fill (css "#email") "dora@example.org")
    (click (css "#save"))
    (expect-text (css "#state") "sending")
    (fill (css "#email") "dora@example.net")
    (advance 100)
    (expect-text (css "#state") "editing")
    (expect-text (css "#email-msg") "")
    ; A 422: the email's message from the server, and the pointer of row 0 lands on its key (r1).
    (click (css "#add"))
    (fill (css "#row-r1") "bad")
    (stub-http "refused" :url "/api/signup" :status 422 :body "{\"errors\":[{\"path\":\"email\",\"message\":\"already registered\"},{\"pointer\":\"#/rows/0/label\",\"detail\":\"not allowed\"}]}")
    (click (css "#save"))
    (expect-request :url "/api/signup" :method "POST" :count 3)
    (expect-text (css "#email-msg") "already registered")
    (expect-text (css "#row-r1-msg") "not allowed")
    (expect-text (css "#state") "editing")
    (expect-focused (css "#email"))
    ; Editing the email drops what the server said about it; the row keeps its own.
    (fill (css "#email") "dora@example.org")
    (expect-text (css "#email-msg") "")
    (expect-text (css "#row-r1-msg") "not allowed")
    ; A save sends the draft with no check, and shows nothing new.
    (stub-http "drafts" :url "/api/drafts" :status 200 :body "saved")
    (click (css "#draft"))
    (expect-request :url "/api/drafts" :method "PUT" :count 1)
    (expect-text (css "#state") "sent")
    (expect-text (css "#row-r1-msg") "")
    (expect-law)))
