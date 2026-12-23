; LD5, the first app of docs/LOAD_DESIGN.md 10 (tests/spec/loads_app): loads in the script of an app
; template, a chain (`projects` waits for `user`), a record of loads, a load with an argument in
; an each (`member(id)`), a component with its own load (Card), a write, a reload, and a failed
; reload that keeps the part. On DVUI (tests/dvui/apps/loads_app, the same script in DVUI
; elements) the first route of a URL wins, so its `Api` gives each run of a request its own URL
; (`/u/1/0`, `/u/1/1`) and counts the runs in the local store. The DVUI driver reads no value of
; a text input, so it checks that the input is the same element where the web checks its text.
(test "loads in an app template: chain, record, rows, component, reload"
  (setup (app "tests/spec/loads_app/app.roc") (app "tests/dvui/apps/loads_app/app.roc" dvui) (seed 1) (hosts web dvui)) (steps
 (only web (stub-http "u1" :url "/u/1" :status 200 :body "Ann" :after 10))
 (only dvui (host route GET "/u/1/0" 200 "Ann" 10))
 (only dvui (host route GET "/u/1/1" 200 "Ann" 10))
 (only dvui (host route GET "/u/1/2" 200 "Ann" 10))
 (only web (stub-http "u2" :url "/u/2" :status 200 :body "Bob" :after 10))
 (only dvui (host route GET "/u/2/0" 200 "Bob" 10))
 (only web (stub-http "u3" :url "/u/3" :status 200 :body "Cy" :after 10))
 (only dvui (host route GET "/u/3/0" 200 "Cy" 10))
 (only web (stub-http "i1" :url "/ids/1" :status 200 :body "a1" :after 5))
 (only dvui (host route GET "/ids/1/0" 200 "a1" 5))
 (only dvui (host route GET "/ids/1/1" 200 "a1" 5))
 (only dvui (host route GET "/ids/1/2" 200 "a1" 5))
 (only web (stub-http "d1" :url "/details/a1" :status 200 :body "p,q" :after 5))
 (only dvui (host route GET "/details/a1/0" 200 "p,q" 5))
 (only dvui (host route GET "/details/a1/1" 200 "p,q" 5))
 (only dvui (host route GET "/details/a1/2" 200 "p,q" 5))
 (only web (stub-http "i2" :url "/ids/2" :status 200 :body "a2" :after 5))
 (only dvui (host route GET "/ids/2/0" 200 "a2" 5))
 (only web (stub-http "d2" :url "/details/a2" :status 200 :body "x" :after 5))
 (only dvui (host route GET "/details/a2/0" 200 "x" 5))
 (only web (stub-http "tm" :url "/team" :status 200 :body "red" :after 5))
 (only dvui (host route GET "/team/0" 200 "red" 5))
 (only web (stub-http "pu" :url "/rename/1" :status 500 :body "no" :after 20))
 (only dvui (host route PUT "/rename/1" 500 "no" 20))
 (click (css "#on")) (expect-text (css "#h1") "... (busy)") (expect-text (css "#p") "wait") (expect-text (css "#h3") "nobody") (expect-text (css "#ol") ".........") (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5)
 (expect-text (css "#h1") "Ann") (expect-text (css "#h2") "Ann of red: pq") (expect-text (css "#b") "2red") (expect-text (css "#h4") "none") (expect-text (css "#h3") "Hi Ann") (expect-text (css "#h5") "Ann") (expect-text (css "#ol") "AnnAnnBobBobCyCy")
 (only web (expect-request :url "/u/1" :method "GET" :count 1)) (only dvui (expect-storage "n/u/1" "1")) (only web (expect-request :url "/u/3" :method "GET" :count 1)) (only dvui (expect-storage "n/u/3" "1")) (only web (expect-request :url "/team" :method "GET" :count 1)) (only dvui (expect-storage "n/team" "1"))
 (click (css "#pick")) (expect-text (css "#h4") "Cy") (only web (expect-request :url "/u/3" :method "GET" :count 1)) (only dvui (expect-storage "n/u/3" "1"))
 ; the part follows a write and a reload, and keeps its elements
 (fill (css "#in") "typed") (only dvui (mark-node (css "#in") "in"))
 (click (css "#rename")) (expect-text (css "#h1") "New") (expect-text (css "#h2") "New of red: pq") (only web (expect-value (css "#in") "typed")) (only dvui (expect-same-node (css "#in") "in"))
 (click (css "#two")) (expect-text (css "#h1") "Bob") (expect-text (css "#p") "wait") (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5)
 (expect-text (css "#h2") "Bob of red: x") (only web (expect-value (css "#in") "")) (expect-text (css "#ol") "AnnAnnBobBobCyCy")
 (fill (css "#in") "bobs") (only dvui (mark-node (css "#in") "in"))
 (click (css "#one")) (expect-text (css "#h2") "Ann of red: pq") (only web (expect-value (css "#in") "")) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5)
 (fill (css "#in") "ann") (only dvui (mark-node (css "#in") "in"))
 (click (css "#reload")) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (only web (expect-value (css "#in") "ann")) (only dvui (expect-same-node (css "#in") "in"))
 (only web (expect-request :url "/ids/1" :method "GET" :count 2)) (only dvui (expect-storage "n/ids/1" "2")) (only web (expect-request :url "/ids/2" :method "GET" :count 1)) (only dvui (expect-storage "n/ids/2" "1"))
 ; a failed reload keeps the part
 (only web (stub-http "u1b" :url "/u/1" :status 500 :body "no" :after 5))
 (only dvui (host route GET "/u/1/3" 500 "no" 5))
 (click (css "#again")) (expect-text (css "#h1") "Ann (busy)") (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (expect-text (css "#h2") "Ann of red: pq") (only web (expect-value (css "#in") "ann")) (only dvui (expect-same-node (css "#in") "in"))
 (expect-law)))
