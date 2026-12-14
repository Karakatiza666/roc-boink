; The Blitz driver's host steps with a spec locator (docs/BOINK_SPECS.md 6.3, SP3b): the
; harness's `expect rect`, `drag`, `wheel` and `bench wheel` on an element a locator finds,
; and the window title. Only the Blitz host runs it (the other runners refuse the spec: the DVUI
; driver has no app of its vocabulary). The box sits in the body's 8 px margin; a drag is a
; move to its start, a press, four moves and a release (five moves).
; Row EV3 (.tmp/design/v004/ev-events.md 6.3, 9): what the window loop does to the pointer
; events of one pass, through the harness verbs of the same pass: three moves give one call
; with three samples (`moves`), two wheel turns one call with their sum (`wheels`), a trackpad
; pinch a zoom wheel (`pinch`); `|lock`, then the raw motion under it and Escape (the spec host
; grabs no cursor, the lock's state is the same); a pen's pressure, tilt and twist (`pen`); a
; checkbox's `input` handlers before its `change` ones (G3).
(test "Pointer: rect, drag, wheel, bench and title on the Blitz host"
  (setup (app "tests/blitz/specs/pointer.roc"))
  (steps
    (only blitz
      (expect-rect (css "#box") 8 8 200 100)
      (drag (css "#pad") 0.1 0.5 0.9 0.5)
      (expect-text (css "#pad") "moves 5")
      (wheel (css "#list") 40)
      (expect-text (css "#scrolled") "scroll 40 60")
      (bench wheel (css "#list") 10 3)
      (expect-document-title "Pointer")
      (size 480 1000)
      (host moves "#ink" 0.1 0.5 0.5 0.5 0.9 0.5)
      (expect-text (css "#inkout") "3")
      (host wheels "#zoom" 30 12)
      (expect-text (css "#zoomout") "42")
      (host pinch "#zoom" 0.25)
      (expect-text (css "#zoomout") "42 -25z")
      (pointer-down (css "#lock"))
      (expect-text (css "#lockout") "down L+")
      (host raw-motion 7 -3)
      (expect-text (css "#lockout") "down L+ mv 7 -3")
      (press "Escape")
      (expect-text (css "#lockout") "down L+ mv 7 -3 L-")
      (host pen "#pen" 0.7 30 -15 90)
      (expect-text (css "#penout") "Pen pr0.7 tilt 30 -15 tw 90")
      (check (css "#order"))
      (expect-text (css "#orderout") "i c"))
    (expect-law)))
