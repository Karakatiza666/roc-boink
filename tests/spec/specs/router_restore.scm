; The second restore of a Back in the web router host (F1, B8; platforms/web/www/router.js, the
; app of router.scm). The restore runs once at once and once more one frame later (the test clock
; runs the frame at `advance`). A scroll made after the first one stays, in the window or in a
; scroll box: the frame that comes next restores nothing. Content that lays out late (the page is
; empty at the first restore and whole at the next frame) is still placed by the second.
(test "router: the second restore keeps a later scroll and serves a late layout"
  (setup
    (app "tests/spec/router/app.roc")
    (hosts web)
    (bare))
  (steps
    (size 800 600)
    (click (css "#about"))
    (expect-text (css "#where") "/router/about at 1")
    (press (css "#box") "End")
    (press (css "#where") "End")
    (expect-scroll 0 2400)
    (click (css "#deep"))
    (expect-text (css "#where") "/router/deep at 2")
    (back)
    (expect-text (css "#where") "/router/about at 1")
    (expect-scroll 0 2400)
    (expect-rect (css "#mark") 0 -2300 20 20)
    ; A scroll of the box after the restore stays.
    (only web (host scroll-to "#box" 0 0))
    (expect-rect (css "#mark") 0 -1400 20 20)
    (advance 16)
    (expect-rect (css "#mark") 0 -1400 20 20)
    (expect-scroll 0 2400)
    ; A scroll of the window after the restore stays.
    (click (css "#deep"))
    (expect-text (css "#where") "/router/deep at 2")
    (back)
    (expect-text (css "#where") "/router/about at 1")
    (expect-scroll 0 2400)
    (press (css "#where") "Home")
    (expect-scroll 0 0)
    (advance 16)
    (expect-scroll 0 0)
    ; Late layout: the page has no height at the first restore.
    (press (css "#where") "End")
    (expect-scroll 0 2400)
    (click (css "#deep"))
    (expect-text (css "#where") "/router/deep at 2")
    (only web (host hide "#page"))
    (back)
    (expect-text (css "#where") "/router/about at 1")
    (only web (host show "#page"))
    (advance 16)
    (expect-scroll 0 2400)))
