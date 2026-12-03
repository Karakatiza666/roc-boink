; KB10 (docs/BOINK_CONSOLIDATE.md): `autofocus`, with Chromium as the reference, on the web and
; Blitz runners with the same lines (Blitz's cargo feature `autofocus`, patch 0062). The first
; element with `autofocus` takes the focus when the app starts, its `focus` handler runs once,
; and the first key goes to it; a second one takes nothing. Once one took the focus, an
; `autofocus` field that the app shows later takes none. The other rules (a disabled or hidden
; candidate is passed over, a later one takes the focus while none did, none takes it from an
; element): blitz-tests `autofocus_candidates`.
(test "KB10 autofocus"
  (setup
    (app "tests/parity/autofocus/app.roc")
    (hosts web blitz))
  (steps
    (expect-focused (css "#t1"))
    (expect-text (css "#seen") "focus 1")
    (press "x")
    (expect-value (css "#t1") "x")
    (expect-value (css "#t2") "")
    (click (css "#more"))
    (expect-count (css "#late") 1)
    (expect-focused (css "#more"))
    (press "y")
    (expect-value (css "#late") "")
    (expect-law)))
