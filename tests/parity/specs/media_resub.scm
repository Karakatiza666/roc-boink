; The web half of tests/parity/media/media_renew.txt as a spec (docs/BOINK_SPECS.md 6.7,
; SP4a), on the web runner only, for its host line `resub`; media_renew.scm is the half both
; runners run. The subscriptions are removed and added again in one update (#renew changes the
; key of their switch): one mount turn from each new subscription, none from the old ones.
(test "Parity media_resub"
  (setup
    (app "examples/scheme_l3/app.roc")
    (bare)
    (hosts web))
  (steps
    (size 200 300)
    (click (css "#renew"))
    (expect-subs 2)
    (expect-text (css "#log") "scheme light, motion no-preference, scheme light, motion no-preference")
    (scheme dark)
    (expect-text (css "#log") "scheme light, motion no-preference, scheme light, motion no-preference, scheme dark")
    (expect-law)
    ; Web only: the same id removed and added twice in one update (the web host line
    ; `resub`, platforms/web/www/test-resub.js): only the last entry sends its first value.
    ; The Blitz host's check of the same rule is the host's unit test `media_resub_is_fresh`
    ; (platforms/blitz/host/src/view.rs).
    (only web (host resub))
    (expect-subs 2)
    (expect-text (css "#log") "scheme light, motion no-preference, scheme light, motion no-preference, scheme dark, scheme dark")
    (expect-law)))
