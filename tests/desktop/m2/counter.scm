; Converted from tests/desktop/m2/counter.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M2 (docs/gpu/blitz-design.md 11):
; examples/desktop/counter.roc on a real Blitz document, no window: clicks are pointer events
; at the buttons' boxes (hit tested by Blitz), the router records the click handlers, the
; engine runs them after the driver. Run by `scripts/desktop.sh test`; the output must equal
; counter.expected.
(test "Desktop m2/counter"
  (setup
    (app "examples/desktop/counter.roc")
    (hosts desktop))
  (steps
    (size 320 200)
    (expect-text (css "#count") "0")
    (click (css "#increment"))
    (click (css "#increment"))
    (click (css "#increment"))
    (expect-text (css "#count") "3")
    (click (css "#decrement"))
    (expect-text (css "#count") "2")
    (only desktop (host expect model "{ count: 2 }"))
    (click (css "#count"))
    (only desktop (host expect dom "<div><button id=\"decrement\">-</button><span id=\"count\">2</span><button id=\"increment\">+</button></div>"))
    (press "Tab")
    (expect-focused (css "#decrement"))
    (expect-law)))
