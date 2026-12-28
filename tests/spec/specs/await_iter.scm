; Iterated `{#each}` over values of `{#await}` parts inside an `{#each}` (the app of
; tests/boink/warn_clean_await_iter): each list reads the value of its own block, in the
; app's template and in a component.
(test "each over an await value: every block shows and picks its own items"
  (setup
    (app "tests/boink/warn_clean_await_iter/app.roc")
    ; The sleeps of the tasks are on the Blitz driver's clock only with a seed.
    (seed 1)
    (hosts web blitz))
  (steps
    (advance 100)
    (advance 100)
    (expect-text (css "main > section:nth-child(2) ul.rows > li:nth-child(1) > button") "y-a y")
    (expect-text (css "main > section:nth-child(2) ul.rows > li:nth-child(1) > em:nth-of-type(2)") "2y")
    (expect-text (css "main > section:nth-child(2) ul.rows > li:nth-child(2) > ul.more > li:nth-child(1)") "more y-b y")
    (expect-text (css "main > section:nth-child(2) ul.rows > li:nth-child(2) > ul.more > li:nth-child(3)") "y-b y")
    (expect-text (css "main > section:nth-child(2) ol.const > li:nth-child(2)") "3 y")
    (expect-text (css "main > section:nth-child(2) ol.match > li:nth-child(2)") "2 y-a y")
    (expect-text (css "main > section:nth-child(2) ol.snippet > li:nth-child(2)") "y-b y")
    (expect-text (css "main > section:nth-child(3) ol.catch > li:nth-child(2)") "bad bad")
    (click (css "main > section:nth-child(2) ul.rows > li:nth-child(2) > button"))
    (expect-text (css "main > b") "y-b y")
    (click (css "main > section:nth-child(2) ul.rows > li:nth-child(1) > em:nth-of-type(2)"))
    (expect-text (css "main > b") "y-a:2 y")
    (click (css "main > section:nth-child(3) ol.catch > li:nth-child(2) > button"))
    (expect-text (css "main > b") "bad bad")
    (click (css ".card > ul:nth-of-type(2) > li:nth-child(2) > button"))
    (expect-text (css "main > b") "c22/c2")
    (expect-law)))
