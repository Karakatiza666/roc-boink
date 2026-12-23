; Edit statements and filtered eaches (docs/GUIDE.md, "Writing lists: edit statements"):
; tests/spec/edit_filter_tpl. A map or a filter of a list that an each shows as it is
; reports the changed rows. An each over `xs.keep_if(p)` places its rows by their place
; among the kept items, so no report reaches it: it reads all its rows again.
(test "edit filter: a filtered each gets no edit report"
  (setup
    (app "tests/spec/edit_filter_tpl/app.roc")
    (hosts web blitz))
  (steps
    (expect-count (css ".kept") 4)
    (click (css "#plain-map"))
    (expect-calls 1)
    (expect-text (css ".plain .n" :nth 1) "1")
    (expect-law)
    (click (css "#plain-drop"))
    (expect-calls 0)
    (expect-count (css ".plain") 3)
    (expect-law)
    (click (css "#kept-map"))
    (expect-calls 9)
    (expect-text (css ".kept .n" :nth 1) "1")
    (expect-law)
    (click (css "#kept-drop"))
    (expect-calls 1)
    (expect-count (css ".kept") 3)
    (expect-law)
    ; A list shown both ways: the report reaches the plain each, and the filtered one is right.
    (click (css "#both-map"))
    (expect-calls 5)
    (expect-text (css ".shown .n" :nth 1) "1")
    (expect-law)
    (click (css "#both-hide"))
    (expect-calls 4)
    (expect-count (css ".all") 4)
    (expect-count (css ".shown") 3)
    (expect-law)))
