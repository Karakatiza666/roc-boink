; Notes (IndexedDB behind JS): the store opens at the start, its notes show, and a save writes the
; note and shows the store again. The store is a task that waits, and the native runner does not
; start such a task, so this spec runs on the web only.
(test "Notes: open the store, save a note, read the list back"
  (setup (hosts web))
  (steps
    (answer-js "Notes.open" handle)
    (answer-js "Notes.all" ok "[]")
    (answer-js "Notes.changes" ok "{}")
    (expect-js-call "Notes.open" 1 "{\"name\":\"notes\",\"version\":1}")
    (expect-js-listening "Notes.changes" 1)
    (answer-js "Notes.put" ok "{}")
    (answer-js "Notes.all" ok "[{\"id\":\"milk\",\"text\":\"milk\"}]")
    (fill (css "#note") "milk")
    (click (css "#save"))
    (expect-js-call "Notes.put" 1 "{\"db\":{\"boink_handle\":1},\"note\":{\"id\":\"milk\",\"text\":\"milk\"}}")
    (expect-text (css "#saved") "Saved")
    (expect-text (css "#notes-list") "milk")))
