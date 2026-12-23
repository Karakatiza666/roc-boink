; examples/loads: a chain, three loads with one pending part, an optimistic rename that the server
; refuses, a reload that fails, a load for each row, and a page with a prefetch and a component.
; The loads of the first page read the files of www/.
(test "loads: chain, rows, refused rename, failed reload, user page"
  (setup (app "examples/loads/app.roc") (initial-location "/loads") (hosts web))
  (steps
 (expect-text (css "#greeting") "Hi Ann")
 (expect-text (css "#all") "Ann of red: compiler, docs")
 (expect-text (css "#rows") "AnnBob")
 (expect-text (css "#chosen") "Choose a user")
 (expect-request :url "/loads/user_1" :method "GET" :count 1)
 (expect-request :url "/loads/user_2" :method "GET" :count 1)
 ; user 2 is in the cache for a row, so to pick them sends no request
 (click (css "#pick")) (expect-text (css "#chosen") "Bob")
 (expect-request :url "/loads/user_2" :method "GET" :count 1)
 ; the new name shows at once, the server refuses it, and the user loads again
 (stub-http "pu" :url "/loads/rename_1" :status 500 :body "no" :after 20)
 (click (css "#rename")) (expect-text (css "#greeting") "Hi New")
 (advance 25)
 (expect-text (css "#greeting") "Hi Ann")
 (expect-request :url "/loads/rename_1" :method "PUT" :count 1)
 (expect-request :url "/loads/user_1" :method "GET" :count 2)
 ; a reload that fails keeps the value, and `problem` has the error
 (stub-http "u1" :url "/loads/user_1" :status 500 :body "no" :after 5)
 (click (css "#reload")) (advance 5)
 (expect-count (css "#problem") 1) (expect-text (css "#greeting") "Hi Ann")
 ; the page of user 1 reads the same cache, and user 2 is there before the reader asks
 (click (css "#ann")) (expect-text (css "#title") "Ann")
 (expect-text (css "#projects") "compiler, docs") (expect-text (css "#cards") "AnnBob")
 (expect-request :url "/loads/user_2" :method "GET" :count 1)
 (expect-law)))
