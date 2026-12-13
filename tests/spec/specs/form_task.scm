; FM1: the tasks of core `Form` (packages/core/Form.roc, tests/spec/form_task.roc) against staged
; responses. An invalid submit touches every field, bumps `focus` and sends nothing; a 422 maps
; its paths (a row's index pointer to the row's key) into the form; editing a field drops what
; the server said about it; an async check that finds a problem refuses the submit before any
; send; a save sends the draft with no check; a request that fails gives the `failed` state. The web
; runner answers the stubs in the page (platforms/web/www/test-http.js).
(test "Form tasks: submit, 422 mapping, async check, save"
  (setup
    (app "tests/spec/form_task.roc")
    (hosts web native))
  (steps
    (expect-text (css "#state") "editing")
    (expect-text (css "#issues") "")
    (expect-text (css "#counts") "submits 0 focus 0 checking 0")
    ; An invalid submit: every issue shows, the focus moves, nothing is sent.
    (click (css "#bad"))
    (expect-text (css "#issues") "")
    (click (css "#blur"))
    (expect-text (css "#issues") "email: required")
    (click (css "#submit"))
    (expect-text (css "#state") "editing")
    (expect-text (css "#issues") "name: required, email: required, rows.k7.label: required")
    (expect-text (css "#counts") "submits 1 focus 1 checking 0")
    ; A 422: the server's paths land on the fields, the row by its key.
    (stub-http "users-422" :url "/api/users" :status 422 :body "{\"errors\":[{\"path\":\"email\",\"message\":\"taken\"},{\"pointer\":\"#/rows/0/label\",\"detail\":\"bad\"}]}")
    (click (css "#dup"))
    (click (css "#submit"))
    (expect-text (css "#state") "editing")
    (expect-text (css "#issues") "email: server taken, rows.k7.label: server bad")
    (expect-text (css "#counts") "submits 1 focus 1 checking 0")
    ; Editing a field drops what the server said about it.
    (click (css "#edit"))
    (expect-text (css "#issues") "rows.k7.label: server bad")
    (expect-text (css "#initial") "dirty")
    ; A success: the draft is the initial value, and the issues are gone.
    (stub-http "users-ok" :url "/api/users" :status 201 :body "")
    (click (css "#ok"))
    (click (css "#submit"))
    (expect-text (css "#state") "sent")
    (expect-text (css "#issues") "")
    (expect-text (css "#initial") "clean")
    ; A request that does not complete.
    (stub-http "users-down" :url "/api/users" :status 200 :body "")
    (stub-http-reject "users-down" :kind network :detail "down")
    (click (css "#ok"))
    (click (css "#submit"))
    (expect-text (css "#state") "failed")
    ; The async check: a taken name shows after the wait, and refuses a submit before any send.
    (stub-http "names-ann" :url "/api/names/ann" :status 200 :body "")
    (stub-http "users-again" :url "/api/users" :status 201 :body "")
    (click (css "#ann"))
    (click (css "#later"))
    (advance 300)
    (expect-text (css "#issues") "name: taken")
    (click (css "#submit"))
    (expect-text (css "#state") "editing")
    (expect-text (css "#issues") "name: taken")
    ; A save sends the draft with no check, and shows nothing new.
    (stub-http "drafts" :url "/api/drafts" :status 200 :body "")
    (click (css "#bad"))
    (click (css "#save"))
    (expect-text (css "#state") "sent")
    (expect-text (css "#issues") "")
    (expect-law)))
