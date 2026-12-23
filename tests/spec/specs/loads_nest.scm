; LD5, the third app of docs/LOAD_DESIGN.md 10 (tests/spec/loads_nest): loads in nested parts. A
; failed load, then a reload; a load in its settled part (`team`) loads only then; a load with
; an argument in the content of a component, and in a `{#match}` case; a key that waits.
(test "loads in nested parts: a settled part, a component's content, a match case"
  (setup (app "tests/spec/loads_nest/app.roc") (hosts web))
  (steps
 (stub-http "u1" :url "/u/1" :status 500 :body "no" :after 10)
 (stub-http "u2" :url "/u/2" :status 200 :body "Bob" :after 10)
 (stub-http "u3" :url "/u/3" :status 200 :body "Cy" :after 10)
 (stub-http "tm" :url "/team" :status 200 :body "red" :after 5)
 (expect-text (css "#c") "choose")
 (expect-request :url "/u/1" :method "GET" :count 0)
 (click (css "#on")) (expect-text (css "#u") "wait") (advance 10) (expect-text (css "#u") "The server answered 500")
 (expect-request :url "/team" :method "GET" :count 0)
 (stub-http "u1b" :url "/u/1" :status 200 :body "Ann" :after 10)
 (click (css "#fix")) (advance 10) (expect-text (css "#u") "Annwaitxwait")
 (expect-request :url "/team" :method "GET" :count 1)
 (advance 5) (advance 5) (expect-text (css "#u") "AnnredxBob")
 (click (css "#n")) (expect-text (css "#u") "Bobredxwait") (advance 10) (expect-text (css "#u") "BobredxCy")
 (click (css "#b")) (expect-text (css "#k") "Cy") (expect-request :url "/u/3" :method "GET" :count 1) (expect-law)))
