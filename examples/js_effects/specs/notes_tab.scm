; Notes: a save of another tab reloads the list.
(test "Notes: a save of another tab reloads the list"
  (setup (hosts web))
  (steps
    (answer-js "Notes.open" handle)
    (answer-js "Notes.all" ok "[]")
    (answer-js "Notes.changes" ok "{}")
    (expect-js-listening "Notes.changes" 1)
    (answer-js "Notes.all" ok "[{\"id\":\"tea\",\"text\":\"tea\"}]")
    (emit-js "Notes.changes" "\"tea\"")
    (expect-text (css "#notes-list") "tea")
    (expect-js-listening "Notes.changes" 1)))
