; LD5, the third app of docs/LOAD_DESIGN.md 10 (tests/spec/loads_nest): loads in nested parts. A
; failed load, then a reload; a load in its settled part (`team`) loads only then; a load with
; an argument in the content of a component, and in a `{#match}` case; a key that waits. On DVUI (tests/dvui/apps/loads_nest) each run of a request has its own URL,
; as in loads_app.scm.
(test "loads in nested parts: a settled part, a component's content, a match case"
  (setup (app "tests/spec/loads_nest/app.roc") (app "tests/dvui/apps/loads_nest/app.roc" dvui) (seed 1) (hosts web dvui))
  (steps
 (only web (stub-http "u1" :url "/u/1" :status 500 :body "no" :after 10))
 (only dvui (host route GET "/u/1/0" 500 "no" 10))
 (only web (stub-http "u2" :url "/u/2" :status 200 :body "Bob" :after 10))
 (only dvui (host route GET "/u/2/0" 200 "Bob" 10))
 (only web (stub-http "u3" :url "/u/3" :status 200 :body "Cy" :after 10))
 (only dvui (host route GET "/u/3/0" 200 "Cy" 10))
 (only web (stub-http "tm" :url "/team" :status 200 :body "red" :after 5))
 (only dvui (host route GET "/team/0" 200 "red" 5))
 (expect-text (css "#c") "choose")
 (only web (expect-request :url "/u/1" :method "GET" :count 0)) (only dvui (expect-no-storage "n/u/1"))
 (click (css "#on")) (expect-text (css "#u") "wait") (advance 10) (expect-text (css "#u") "The server answered 500")
 (only web (expect-request :url "/team" :method "GET" :count 0)) (only dvui (expect-no-storage "n/team"))
 (only web (stub-http "u1b" :url "/u/1" :status 200 :body "Ann" :after 10))
 (only dvui (host route GET "/u/1/1" 200 "Ann" 10))
 (click (css "#fix")) (advance 10) (expect-text (css "#u") "Annwaitxwait")
 (only web (expect-request :url "/team" :method "GET" :count 1)) (only dvui (expect-storage "n/team" "1"))
 (advance 5) (advance 5) (expect-text (css "#u") "AnnredxBob")
 (click (css "#n")) (expect-text (css "#u") "Bobredxwait") (advance 10) (expect-text (css "#u") "BobredxCy")
 (click (css "#b")) (expect-text (css "#k") "Cy") (only web (expect-request :url "/u/3" :method "GET" :count 1)) (only dvui (expect-storage "n/u/3" "1")) (expect-law)))
