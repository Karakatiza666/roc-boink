; Converted from tests/desktop/m2/events.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M2: the event router
; (tests/desktop/m2/events.roc) on a real Blitz document. The app writes every event it gets
; into #log ("|" between entries). The focus moves on pointerdown (our Blitz patch 0003, as
; browsers do on mousedown), so the field's `blur` comes before the submit button's `submit`;
; `submit` and `change` are Blitz's own events (patches 0001, 0002).
(test "Desktop m2/events"
  (setup
    (app "tests/desktop/m2/events.roc")
    (hosts desktop))
  (steps
    (size 400 300)
    (click (css "#name"))
    (expect-focused (css "#name"))
    (only desktop (host type "#name" "ab"))
    (press "Tab")
    (expect-focused (css "#go"))
    (click (css "#name"))
    (press "Enter")
    (click (css "#go"))
    (click (css "#agree"))
    (click (css "#agree-label"))
    (expect-checked (css "#agree") false)
    (only desktop (host dblclick "#dbl"))
    (press "Control+Escape")
    (expect-text (css "#log") "resize|focus true|keydown a|keydown b|keydown Tab|change ab|blur ab|focus false|focus true|keydown Enter|doc Enter Enter ctrl=False|submit ab|blur ab|focus false|submit ab|agree true|agree false|dblclick|doc Escape Escape ctrl=True")
    (expect-count (css "p") 4)
    (only desktop (host expect hidden "#linked"))
    (pointer-move (css "#hoverme"))
    (click (css "#hoverme"))
    (pointer-move (css "#dbl"))
    (wheel (css "#box") 120)
    (expect-text (css "#scrolled") "scrolled")
    (expect-text (css "#ticks") "0")
    (wait 400)
    (expect-text (css "#ticks") "3")
    (expect-text (css "#log") "resize|focus true|keydown a|keydown b|keydown Tab|change ab|blur ab|focus false|focus true|keydown Enter|doc Enter Enter ctrl=False|submit ab|blur ab|focus false|submit ab|agree true|agree false|dblclick|doc Escape Escape ctrl=True|enter|down|leave")
    (expect-law)))
