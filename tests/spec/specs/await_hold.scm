; An await task holds the field paths that it read at its start (AWH, docs/EFFECT_DESIGN.md 6):
; here `row.url`, a long Str of an item, during its request, and not the item with its list
; `tags`. A write of `tags` while the task waits keeps the law (tests/spec/await_hold). Web only.
(test "await: the task holds one field of an item while it waits; the law stays"
  (setup
    (app "tests/spec/await_hold/app.roc")
    (hosts web))
  (steps
    (stub-http "feed" :url "/feed/a-long-address" :status 200 :body "x" :after 200)
    (click (css ".long"))
    (click (css ".tag"))
    (click (css "#go"))
    (expect-request :url "/feed/a-long-address" :method "GET" :count 1)
    (expect-text (css ".got") "wait")
    (expect-law)
    (click (css ".tag"))
    (expect-text (css ".tags") "t,t")
    (expect-law)
    (advance 300)
    (expect-text (css ".got") "x")
    (expect-law)))
