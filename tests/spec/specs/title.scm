; `<boink:title>` (row RT10, docs/GUIDE.md "Titles"): tests/spec/title_tpl. The title of the
; document or window is the text of the last mounted title node; when it goes, the one before it
; shows again; a change of its text replaces it in its place (a layout title that changes does
; not jump over a mounted page title).
(test "title: the last mounted shows, then the one before it"
  (setup
    (app "tests/spec/title_tpl/app.roc")
    (hosts native web blitz))
  (steps
    (expect-document-title "Count 0")
    (click (test-id "inc"))
    (expect-document-title "Count 1")
    (click (test-id "detail"))
    (expect-document-title "Detail 1")
    (click (test-id "inc"))
    (expect-document-title "Detail 2")
    (click (test-id "extra"))
    (expect-document-title "Extra")
    (click (test-id "detail"))
    (expect-document-title "Extra")
    (click (test-id "extra"))
    (expect-document-title "Count 2")
    (click (test-id "detail"))
    (expect-document-title "Detail 2")
    (click (test-id "extra"))
    (expect-document-title "Extra")
    (click (test-id "extra"))
    (expect-document-title "Detail 2")
    (click (test-id "detail"))
    (expect-document-title "Count 2")
    (click (test-id "detail"))
    (expect-document-title "Detail 2")
    (click (test-id "mark"))
    (expect-document-title "Detail 2")
    (click (test-id "detail"))
    (expect-document-title "Count 2!")
    (expect-law)))
