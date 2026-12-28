; Recursive snippets whose nodes get the item of an `{#each}` around the render (the app of
; tests/boink/warn_clean_rec_outer): a node two levels down reads and writes that item, on the op
; list. `#one` has a group "p" and a group "q", each with the nodes r, a, b.
(test "recursion: a node below the top reads and writes the item around the render"
  (setup
    (app "tests/boink/warn_clean_rec_outer/app.roc")
    (hosts web blitz))
  (steps
    (expect-text (css "#one > li:nth-child(2) > ul > li > ul > li > button.add") "a:q:0")
    (click (css "#one > li:nth-child(2) > ul > li > ul > li > button.add"))
    (expect-text (css "#one > li:nth-child(2) > ul > li > ul > li > button.add") "a:q:1")
    (expect-text (css "#one > li:nth-child(2) > ul > li > button.add") "r:q:1")
    (expect-text (css "#one > li:nth-child(1) > ul > li > ul > li > button.add") "a:p:0")
    (expect-law)
    (fill (css "#one > li:nth-child(2) > ul > li > ul > li > input") "hi")
    (expect-text (css "#one > li:nth-child(2) > ul > li > span > i") "hi")
    (expect-text (css "#one > li:nth-child(1) > ul > li > ul > li > span > i") "")
    (click (css "#one > li:nth-child(2) > ul > li > ul > li > b"))
    (expect-text (css "#one > li:nth-child(2) > ul > li > b") "r-q1-1-q")
    (expect-text (css "#one > li:nth-child(1) > ul > li > ul > li > b") "a-p1-0-p")
    (expect-law)
    (click (css "button.rev"))
    (click (css "#one > li:nth-child(1) > ul > li > ul > li > button.add"))
    (expect-text (css "#one > li:nth-child(1) > ul > li > button.add") "r:q:2")
    (expect-text (css "#one > li:nth-child(2) > ul > li > button.add") "r:p:0")
    (expect-law)
    (click (css "#one > li:nth-child(1) > button.drop"))
    (click (css "#one > li > ul > li > ul > li > button.add"))
    (expect-text (css "#one > li > ul > li > button.add") "r:p:1")
    (expect-law)
    (click (css "#two > li:nth-child(2) > ul > li > ul > li > ul > li > button.pair"))
    (expect-text (css "#two > li:nth-child(2) > ul > li > ul > li > ul > li > button.pair") "a:y:u:0:10")
    (expect-text (css "#two > li:nth-child(1) > ul > li:nth-child(2) > ul > li > button.pair") "r:x:t:1:0")
    (expect-law)))
