; View transitions of the web router host (F1, B2; platforms/web/www/router.js, the app of
; router.scm). Two route changes in quick succession: the newer transition skips the older, and
; its `ready` promise rejects with an AbortError, which is no failure and no unhandled rejection.
; A failure inside the transition's own callback (here `window.scrollTo` throws in the restore of
; a Back) still gives an unhandled rejection.
(test "router: a skipped view transition is no unhandled rejection"
  (setup
    (app "tests/spec/router/app.roc")
    (hosts web)
    (bare))
  (steps
    (size 800 600)
    (expect-text (css "#where") "/router?early=1 at 0")
    (click (css "#about"))
    (click (css "#slash"))
    (click (css "#push-x"))
    (expect-text (css "#where") "/router/x?n=1 at 3")
    (click (css "#tr"))
    (only web (host watch-rejections))
    (only web (host back-fast 2))
    (expect-text (css "#where") "/router/about at 1")
    (only web (host expect-rejections 0))
    (only web (host break-scroll))
    (forward)
    (expect-text (css "#where") "/router/slash at 2")
    (only web (host expect-rejections some))))
