; RT11 on the Blitz host (tests/blitz/leave/app.roc): the window close of an app with a mounted
; `<boink:leave>`. The close of the main window ends the app, so each window with a guard is asked
; once, "Discard unsaved changes?" (rfd's dialog in a real window; the spec host's answer here:
; Cancel, unless `(host dialog discard)`). A Cancel keeps the app; Discard for every window ends it.
; Under a Fragment guard a click on a fragment link is the router's push, which is held (no scroll
; by Blitz itself). tests/spec/specs/leave.scm has the holding of every level on all hosts.
(test "leave: the Blitz close asks each guarded window; fragment links"
  (setup
    (app "tests/blitz/leave/app.roc")
    (hosts blitz))
  (steps
    (close-window)
    (expect-held "none")
    (only blitz (host expect asked 0))
    (fill (css "#draft") "x")
    (close-window)
    (expect-held "close")
    (only blitz (host expect asked 1))
    ; Two windows with a guard: one question each. A Cancel at the first keeps the app.
    (click (css "#open_prefs"))
    (fill (css "#note") "n")
    (close-window)
    (expect-held "close")
    (only blitz (host expect asked 2))
    (only blitz (host dialog discard))
    (close-window)
    (expect-held "none")
    (only blitz (host expect asked 4))
    ; A fragment link under a Fragment guard: held, then dropped.
    (click (css "#anchors"))
    (click (css "#frag"))
    (expect-text (css "#held") "push /#end")
    (expect-current-location "/")
    (click (css "#stay"))
    (expect-text (css "#held") "none")
    (expect-law)))
