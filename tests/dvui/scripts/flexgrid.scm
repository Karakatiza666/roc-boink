; Converted from tests/dvui/scripts/flexgrid.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). CSS M3 (tests/dvui/apps/flexgrid.roc): the Taffy layout of
; a `Dvui.layout(Css)` window. The rects: grow 1:2 of 300 free px next to a 100 px basis;
; shrink 150+150 into 200, weighted by shrink x basis (1:3: b1 125, b2 75); four 60 px boxes
; wrapping 3 + 1 at a 4 px gap; areas (head over 400, side 100, main 300, stretched to the 20
; and 30 px rows); spans (p1 two tracks, p3 rows 1 to 3 in the 4th column: 40 px); abs at
; right 10 / bottom 5 of its 200x60 box; 50 % and 25 % of 300; the wrapped words beside side2
; in 150 px.
(test "DVUI scripts/flexgrid"
  (setup
    (app "tests/dvui/apps/flexgrid.roc" dvui)
    (hosts dvui-walk))
  (steps
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/flexgrid.rects")
      ; Nothing changes: no layout runs.
      (host bench 10)
      (host expect layouts 0)
      ; 10,000 rows in a 120 px scroll: only a screenful walked, at the speed of the DVUI layout.
      (host expect walked_max "#list" 12)
      (host bench 30)
      (host expect walk_us 2000)
      (host scroll "#list" 100000)
      (host expect walked_max "#list" 12)
      (host bench 30)
      (host expect walk_us 2000))
    ; A class change that resizes boxes (and b1's flex-basis only, which the typed style does
    ; not carry: 50 + 150 fit, nothing shrinks): one layout (and the settle frames after it).
    (click (css "#widen"))
    (only dvui-walk (host expect layouts_max 3))
    (expect-text (css "#widen") "Widen")
    (only dvui-walk (host expect rects "tests/dvui/goldens/flexgrid-wide.rects"))
    (expect-law)))
