; LD5, the routed app of docs/LOAD_DESIGN.md 10 (tests/spec/loads_routes): a load of the team in the
; root layout, a nested layout (`people`) with a load of the same key (one request) and a load
; at the key of its own state, and a page with a chain, a prefetch (`next`) and a component with
; a load in each row. A row goes while it loads; a prefetched user sends no request; a write and
; a reload of a load.
(test "loads in a routed app: root layout, nested layout, page"
  (setup (app "tests/spec/loads_routes/app.roc") (initial-location "/loads_routes") (hosts web))
  (steps
 (stub-http "tm" :url "/team" :status 200 :body "red" :after 5)
 (stub-http "u1" :url "/u/1" :status 200 :body "Ann" :after 40)
 (stub-http "u2" :url "/u/2" :status 200 :body "Bob" :after 10)
 (stub-http "u3" :url "/u/3" :status 200 :body "Cy" :after 30)
 (stub-http "u4" :url "/u/4" :status 200 :body "Di" :after 30)
 (stub-http "i1" :url "/ids/1" :status 200 :body "a1" :after 5)
 (stub-http "d1" :url "/details/a1" :status 200 :body "p,q" :after 5)
 (stub-http "i2" :url "/ids/2" :status 200 :body "a2" :after 5)
 (stub-http "d2" :url "/details/a2" :status 200 :body "x" :after 5)
 (expect-text (css "#page") "home")
 (click (css "#show-team")) (advance 5) (expect-text (css "#team") "red")
 (click (css "#one")) (expect-text (css "#user") "wait") (expect-text (css "#title") "wait")
 (advance 10)
 (expect-text (css "ul") "Bobwaitwait")
 ; the first row goes, and the second while it loads
 (click (css "#rev")) (click (css "#rev"))
 (advance 10) (advance 10) (advance 10) (advance 10) (advance 5) (advance 5)
 (expect-text (css "ul") "Di") (expect-text (css "#title") "Ann: p+q") (expect-text (css "b") "p,q")
 (expect-text (css "#team") "red") (expect-text (css "#crew") "crew red") (expect-text (css "#head") "lead Di")
 (expect-request :url "/team" :method "GET" :count 1) (expect-request :url "/u/4" :method "GET" :count 1)
 (expect-request :url "/u/3" :method "GET" :count 1)
 ; user 2 is the prefetched one: no request, only its projects; the page of user 1 and its rows go
 (click (css "#two")) (expect-text (css "#user") "Bob")
 (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5) (advance 5)
 (expect-text (css "#title") "Bob: x")
 (expect-request :url "/u/2" :method "GET" :count 1)
 (expect-request :url "/u/3" :method "GET" :count 1)
 (click (css "#mine")) (expect-text (css "#title") "Mine: x")
 (click (css "#home")) (expect-text (css "#page") "home") (expect-count (css "#crew") 0)
 (click (css "#two")) (expect-text (css "#title") "Mine: x")
 (expect-request :url "/u/2" :method "GET" :count 1)
 (click (css "#reload")) (advance 10) (advance 5) (expect-text (css "#title") "Bob: x")
 (expect-request :url "/u/2" :method "GET" :count 2) (expect-law)))
