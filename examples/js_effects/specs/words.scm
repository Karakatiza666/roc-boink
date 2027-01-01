; One call (Words.count, JS with no package): the typed answer is the text of the page, and the
; call gets the text that the field has.
(test "Words: the count of a text, from one call of JS"
  (setup (hosts native web))
  (steps
    (answer-js "Words.count" ok "{\"words\":3,\"chars\":15}")
    (fill (css "#words-field") "hello big world")
    (click (css "#count"))
    (expect-js-call "Words.count" 1 "\"hello big world\"")
    (expect-text (css "#counts") "3 words, 15 characters")))
