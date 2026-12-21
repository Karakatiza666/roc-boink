; examples/promises_l3/app.roc (keys.scm says more): two label scopes whose labels miss what they read.
; The write in scope "x" skips scope "y", which also reads `a`: "y" is stale, so the render law
; breaks too, at the span of "y". A write elsewhere tells nothing more, and the checkpoint
; (`expect-react`) reads past the claimed line and the claimed law, as `expect-law` does.
(test "promises: a label scope that misses what it reads"
  (setup
    (app "examples/promises_l3/app.roc")
    (hosts web))
  (steps
    (click (css "#x"))
    (expect-promise "broken promise: read set: after the \"click\" handler, whose write set the template states, a hole changed from \"y=0\" to \"y=1\"")
    (expect-law-fail "render y=1, live DOM y=0")
    (click (css "#log"))
    (expect-law)
    (expect-react "log" :skip starts cancels ends running)))
