; The SSR example's page of another request (DP2): five items and another name, built by
; the browser from the same flags string the server embedded (ssr_items.scm has /items/3).
(test "ssr: another request gives another model"
  (setup
    (page "/items/5?name=Bo")
    (hosts web))
  (steps
    (expect-adopted)
    (expect-count (css "#items li") 5)
    (expect-text (css "#item-5") "item 5")
    (expect-text (css "#hello") "Hello, Bo!")
    (expect-attr (css "#hello") title "Bo")
    (click (css "#inc"))
    (expect-text (css "#count") "1")))
