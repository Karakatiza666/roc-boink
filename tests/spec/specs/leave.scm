; `<boink:leave>` (row RT11): tests/spec/leave_tpl, with the programmatic `Router`. A guard holds
; an in-app navigation that changes a part of the URL at or above its level (`Path`, the default;
; `Query`; `Fragment`): the host does not make it and the app's `nav.held` shows it, until
; `Router.stay!` drops it or `Router.proceed!` makes it once. A query-only move passes a Path guard,
; and a fragment-only one a Query guard. While any guard is mounted the window's close asks
; (the web: `beforeunload`); with none it closes. A component's own guard counts too. The web takes
; the `navigate` to a fragment of the same page as a link click (router.js), the Blitz host as a push.
(test "leave: guards hold by level, proceed and stay, the close"
  (setup
    (app "tests/spec/leave_tpl/app.roc")
    (hosts native web blitz))
  (steps
    (click (test-id "home"))
    (expect-current-location "/")
    (close-window)
    (expect-held "none")
    ; A draft: the Path guard. The close asks; a path push is held, then dropped.
    (fill (test-id "draft") "x")
    (close-window)
    (expect-held "close")
    (click (test-id "about"))
    (expect-text (test-id "held") "push /about")
    (expect-current-location "/")
    (click (test-id "stay"))
    (expect-text (test-id "held") "none")
    (expect-current-location "/")
    ; A query-only push passes the Path guard.
    (click (test-id "tab"))
    (expect-current-location "/?tab=2")
    ; Under Query, a Back that changes the query is held (the web undoes it), then made once.
    (click (test-id "tabs"))
    (back)
    (expect-text (test-id "held") "pop /")
    (expect-current-location "/?tab=2")
    (click (test-id "proceed"))
    (expect-text (test-id "held") "none")
    (expect-current-location "/")
    (click (test-id "tab"))
    (expect-text (test-id "held") "push /?tab=2")
    (click (test-id "proceed"))
    (expect-current-location "/?tab=2")
    ; Under Fragment, a fragment link of the same page is held, and so is a fragment-only Back.
    (click (test-id "tabs"))
    (click (test-id "anchors"))
    (navigate "/?tab=2#notes")
    (expect-text (test-id "held") "push /?tab=2#notes")
    (expect-current-location "/?tab=2")
    (click (test-id "proceed"))
    (expect-current-location "/?tab=2#notes")
    (back)
    (expect-text (test-id "held") "pop /?tab=2")
    (click (test-id "stay"))
    (expect-text (test-id "held") "none")
    (expect-current-location "/?tab=2#notes")
    ; The Fragment guard alone holds a path push too (the levels nest).
    (fill (test-id "draft") "")
    (click (test-id "about"))
    (expect-text (test-id "held") "push /about")
    (click (test-id "stay"))
    ; No guard true: the close goes through.
    (click (test-id "anchors"))
    (close-window)
    (expect-held "none")
    ; The component's guard holds a path push and the close.
    (fill (test-id "note") "n")
    (click (test-id "about"))
    (expect-text (test-id "held") "push /about")
    (close-window)
    (expect-held "close")
    (click (test-id "proceed"))
    (expect-current-location "/about")
    (expect-text (test-id "held") "none")
    (expect-law)))
