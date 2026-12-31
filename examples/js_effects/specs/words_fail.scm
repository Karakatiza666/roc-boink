; Words: a JS failure is a line of the page.
(test "Words: a JS failure is a line of the page"
  (setup (hosts native web))
  (steps
    (answer-js "Words.count" throw "no counter")
    (fill (css "#words-field") "x")
    (click (css "#count"))
    (expect-text (css "#counts") "The JavaScript threw: no counter")))
