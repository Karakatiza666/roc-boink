; A script's click on an inline element that wraps hit the parent: it was at the centre of
; the box around both parts.
(test "Blitz queue/inline_click"
  (setup
    (app "tests/blitz/queue/inline_click.roc")
    (hosts blitz))
  (steps
    (size 480 800)
    (click (css "#input"))
    (click (css "#img"))
    (click (css "#select"))
    (click (css "#button"))
    (click (css "#progress"))
    (click (css "#block"))
    (click (css "#link"))
    (click (css "#span"))
    (click (css "#wrapped-after-input"))
    (click (css "#wrapped-in-text"))
    (click (css "#rtl"))
    (click (css "#rtl-wrapped"))
    (only blitz (host scroll "#scroller" 30))
    (click (css "#scrolled"))
    (expect-text (css "#log") "input img select button progress block link span wrapped-after-input wrapped-in-text rtl rtl-wrapped scrolled ")
    (expect-law)))
