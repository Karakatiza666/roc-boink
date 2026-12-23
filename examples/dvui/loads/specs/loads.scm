; examples/dvui/loads: the loads of an app in DVUI elements. The first route of a URL wins on
; DVUI, so each request has one answer.
(test "loads on DVUI: chain, rows, refused rename"
  (setup (app "examples/dvui/loads/app.roc" dvui) (seed 1) (hosts dvui))
  (steps
 (only dvui (host route GET "http://localhost:8788/loads/user_1" 200 "Ann" 10))
 (only dvui (host route GET "http://localhost:8788/loads/user_2" 200 "Bob" 10))
 (only dvui (host route GET "http://localhost:8788/loads/team" 200 "red" 5))
 (only dvui (host route GET "http://localhost:8788/loads/ids_1" 200 "a1" 5))
 (only dvui (host route GET "http://localhost:8788/loads/details_a1" 200 "compiler,docs" 5))
 (only dvui (host route PUT "http://localhost:8788/loads/rename_1" 500 "no" 20))
 (click (css "#open"))
 (expect-text (css "#all") "wait") (expect-text (css "#chosen") "Choose a user")
 (advance 10) (advance 5) (advance 5) (advance 5)
 (expect-text (css "#greeting") "Hi Ann") (expect-text (css "#all") "Ann of red: compiler, docs") (expect-text (css "#rows") "AnnBob")
 (click (css "#pick")) (expect-text (css "#chosen") "Bob")
 (click (css "#rename")) (expect-text (css "#greeting") "Hi New")
 (advance 25) (advance 10) (advance 10)
 (expect-text (css "#greeting") "Hi Ann")
 (click (css "#reload")) (advance 10) (advance 5) (expect-text (css "#greeting") "Hi Ann")
 (expect-law)))
