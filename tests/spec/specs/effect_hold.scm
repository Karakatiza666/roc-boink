; An effect task holds what `run` read at its start (EF4d, docs/EFFECT_DESIGN.md 6): here
; `feed.url`, a long Str of the model, during its request. A write while the task waits keeps
; the law: the check host checks the start of a task node, not the parts that its task holds
; (tests/spec/effect_hold_tpl). Web only.
(test "effect: the task holds a long Str of the model while it waits; the law stays"
  (setup
    (app "tests/spec/effect_hold_tpl/app.roc")
    (hosts web))
  (steps
    (stub-http "feed" :url "/feed/a-long-address" :status 200 :body "x" :after 200)
    (click (css "#long"))
    (click (css "#go"))
    (expect-request :url "/feed/a-long-address" :method "GET" :count 1)
    (click (css "#bump"))
    (expect-text (css "#n") "1")
    (expect-law)
    (advance 300)
    (expect-text (css "#items") "x")
    (expect-law)))
