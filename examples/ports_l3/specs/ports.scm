; The ports example (examples/ports_l3/app.roc): `init!` sends "listening" on port
; "status"; each message on port "excitement" runs the Ctx handler, which
; sends the next level on port "level". At level 3 the subscription leaves.
(test "Ports: three messages raise the level, then the subscription leaves"
  (setup (app "examples/ports_l3/app.roc"))
  (steps
    (expect-port-sent "status" 1 "listening")
    (expect-subs 1)
    (emit-port "excitement" "\"\"")
    (expect-text (css "#level") "Your excitement level for Roc: 1")
    (expect-port-sent "level" 1 "1")
    (emit-port "excitement" "\"\"")
    (emit-port "excitement" "\"\"")
    (expect-port-sent "level" 3 "3")
    (expect-visible (css "#capped"))
    (expect-subs 0)
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
