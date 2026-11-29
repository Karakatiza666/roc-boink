; Converted from tests/dvui/scripts/cull.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Culling (tests/dvui/apps/cull.roc): 100,000 keyed rows (20
; or 40 px) in a 400 px scroll. Only the visible rows (plus one on each side) are walked.
(test "DVUI scripts/cull"
  (setup
    (app "tests/dvui/apps/cull.roc" dvui)
    (hosts dvui-walk))
  (steps
    (only dvui-walk
      (host expect walked_max "#list" 40)
      (host expect culled "#list" 0 16)
      (host bench 30)
      (host expect walk_us 2000)
      ; Scrolled far down: still a screenful walked (the offset then follows the first visible
      ; row while the rows around it get measured).
      (host scroll "#list" 1000000)
      (host expect walked_max "#list" 40)
      (host bench 30)
      (host expect walk_us 2000)
      ; Inserts and removes above the viewport keep the first visible row in place.
      (host mark_top "#list"))
    (click (css "#ins"))
    (only dvui-walk (host expect top_kept "#list"))
    (click (css "#ins"))
    (only dvui-walk (host expect top_kept "#list"))
    (click (css "#del"))
    (only dvui-walk
      (host expect top_kept "#list")
      ; A click on a visible row changes its height; the rows above keep their place.
      (host mark_top "#list"))
    (click (text "row 39192"))
    (only dvui-walk
      (host expect top_kept "#list")
      ; Back near the top: the first rows again.
      (host scroll "#list" 0)
      (host expect culled "#list" 0 16)
      ; A keyed move (the last row to the front) keeps the offset (following the first visible
      ; row would scroll by one row). Near the top every row above is measured, so no estimate
      ; changes either.
      (host scroll "#list" 200)
      (host mark_top "#list"))
    (click (css "#move"))
    (only dvui-walk
      (host expect offset_kept "#list")
      (host expect offset "#list" 200))
    (expect-law)))
