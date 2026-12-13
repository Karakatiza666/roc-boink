; Each locator kind once, the test clock and an in-app move (tests/spec/spec_page.roc).
; The native and the web runner (the clock and the location of the Blitz host differ) give the lines of locators.verdict (spec-native, spec-web).
(test "Locators: each kind once, the clock and navigate"
  (setup (app "tests/spec/spec_page.roc") (hosts web native))
  (steps
    (click (role button :name "Add"))
    (expect-text (label "clicks") "1")
    (fill (label "Name") "Ada")
    (expect-text (test-id "greeting") "Hello Ada")
    (click (text "Add"))
    (expect-text (css "span[aria-label]") "2")
    (expect-count (css "span") 2)
    (expect-text (css "span" :nth 1) "Ticks")
    (advance 250)
    (expect-text (label "Ticks") "2 at 200")
    (advance 50)
    (expect-text (label "Ticks") "3 at 300")
    (navigate "/a")
    (expect-current-location "/a")
    (expect-text (css "p.path") "at /a")
    (expect-law)))
