; JF3, RD1b (M1, M6, M7, J8): a server render that matches the view is adopted as it is: every
; element under #app is the server's node, no repair line, the controls the user did not touch
; get the view's state with nothing delivered, and the app works (a click, a fill). Web only: a
; served page whose boot is held (test-hold.js), as every spec of examples/hydrate_repair_l3.
(test "hydration: a matching server render is adopted with no repair"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (only web (host release-boot))
    (expect-hydrated)
    (only web (host expect-repairs 0))
    (expect-text (css "#log") "")
    (expect-value (css "#name") "Ada")
    (expect-checked (css "#small") true)
    (expect-value (css "#fruit") "kiwi")
    (expect-law)
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (fill (css "#name") "Bo")
    (expect-text (css "#hello") "Hello, Bo!")
    (expect-text (css "#log") "i:name")
    (expect-law)))
