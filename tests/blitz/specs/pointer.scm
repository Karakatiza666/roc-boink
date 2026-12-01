; The Blitz driver's host steps with a spec locator (docs/BOINK_SPECS.md 6.3, SP3b): the
; harness's `expect rect`, `drag`, `wheel` and `bench wheel` on an element a locator finds,
; and the window title. Only the Blitz host runs it (the other runners refuse the spec: the DVUI
; driver has no app of its vocabulary). The box sits in the body's 8 px margin; a drag is a
; move to its start, a press, four moves and a release (five moves).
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
      (expect-document-title "Pointer"))
    (expect-law)))
