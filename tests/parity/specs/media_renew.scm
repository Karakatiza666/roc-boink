; tests/parity/media/media_renew.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; Blitz runners with the same lines. The subscriptions are removed and added again in one
; update (#renew changes the key of their switch): one mount turn from each new subscription,
; none from the old ones. The web runner's `resub` check of the same rule is media_resub.scm.
(test "Parity media_renew"
  (setup
    (app "examples/scheme_l3/app.roc")
    (bare)
    (hosts web blitz))
  (steps
    (size 200 300)
    (click (css "#renew"))
    (expect-subs 2)
    (expect-text (css "#log") "scheme light, motion no-preference, scheme light, motion no-preference")
    (scheme dark)
    (expect-text (css "#log") "scheme light, motion no-preference, scheme light, motion no-preference, scheme dark")
    (expect-law)))
