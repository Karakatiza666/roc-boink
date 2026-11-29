; Converted from tests/dvui/scripts/widgets3.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Widgets 3 (tests/dvui/apps/widgets3.roc) through DVUI's
; testing backend. Regenerate the goldens after an intended change with BOINK_GOLDEN_WRITE=1,
; then review.  Window subscriptions: each gets its value once at mount, then on every change.
(test "DVUI scripts/widgets3"
  (setup
    (app "tests/dvui/apps/widgets3.roc" dvui)
    (hosts dvui-walk))
  (steps
    (expect-text (css "#size") "640x480")
    (expect-text (css "#focus") "+")
    (expect-text (css "#look") "light full 1")
    (only dvui-walk (host resize 800 500))
    ; Labels (C4e): `on_resize` is in `scope("size")`: only the size label runs (5 before).
    (expect-calls 1)
    (only dvui-walk (host expect dispatched "resize window 800\t500"))
    (expect-text (css "#size") "800x500")
    (only dvui-walk
      (host resize 800 500)
      (host expect dispatched)
      (host window_focus "false")
      (host expect dispatched "focus window false")
      (host window_focus "true"))
    (expect-text (css "#focus") "+-+")
    (scheme dark)
    (only dvui-walk
      (host expect dispatched "appearance window dark\t0\t1")
      (host motion reduce))
    (expect-text (css "#look") "dark reduced 1")
    (only dvui-walk (host motion full))
    (scheme light)
    (expect-text (css "#look") "light full 1")
    (only dvui-walk
      (host quit)
      (host expect dispatched "quit window system"))
    (expect-text (css "#quit") "system")
    (only dvui-walk (host resize 640 480))
    ;
    ; Transitions on DVUI's clock (100 ms a frame on the testing backend; a transition asks
    ; for its frames with a 16 ms timer, so a step ends with it running): a 200 ms model
    ; color change starts in the frame after the click, is at ease-out(0.5) one frame later,
    ; and done the frame after.
    (click (css "#go_motion"))
    (only dvui-walk
      (host expect transitions 0)
      (host expect styles "tests/dvui/goldens/widgets3-motion.styles"))
    (click (css "#lamp"))
    (only dvui-walk
      (host expect transitions 1)
      (host frames 1)
      (host expect transitions 1)
      (host expect styles "tests/dvui/goldens/widgets3-lamp-half.styles")
      (host frames 1)
      (host expect transitions 0)
      (host expect styles "tests/dvui/goldens/widgets3-lamp-red.styles")
      ; Reduced motion: the change is at once.
      (host motion reduce))
    (click (css "#lamp"))
    (only dvui-walk
      (host expect transitions 0)
      (host expect styles "tests/dvui/goldens/widgets3-lamp-blue.styles")
      (host motion full))
    ; A button's hover color through its transition, and back.
    (pointer-move (css "#soft"))
    (only dvui-walk
      (host frames 3)
      (host expect transitions 0)
      (host expect styles "tests/dvui/goldens/widgets3-soft-hover.styles"))
    (pointer-move (css "#lamp"))
    (only dvui-walk
      (host frames 3)
      (host expect styles "tests/dvui/goldens/widgets3-soft-back.styles"))
    ; animate: the children fade in when mounted (DVUI's AnimateWidget runs to its end).
    (click (css "#reveal"))
    (expect-text (css "#fader") "faded in")
    (only dvui-walk
      (host expect transitions 0)
      ; An expander with a transition: the body grows in.
      (host expect shown "#inner" "false")
      (host press "#exp")
      (host expect shown "#inner" "true")
      (host expect rects "tests/dvui/goldens/widgets3-motion.rects"))
    ;
    ; Tree view: host-owned expansion (all closed), the selection in the model.
    (click (css "#go_tree"))
    (only dvui-walk
      (host expect shown "#files tree_row" "true" @0)
      (host expect shown "#files tree_row" "false" @1)
      (host expect shown "#files tree_row" "true" @4)
      (host click_at "#files tree_row" 8 9 @0))
    (expect-text (css "#sel") "sel  +src")
    (only dvui-walk
      (host expect shown "#files tree_row" "true" @1)
      (host expect shown "#files tree_row" "true" @2)
      (host expect shown "#files tree_row" "false" @3)
      (host click_at "#files tree_row" 24 9 @2)
      (host click_at "#files tree_row" 60 9 @3))
    (expect-text (css "#sel") "sel src/ui/view.roc +src+src/ui")
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/widgets3-tree.rects")
      ; Closing src hides its whole subtree (src/ui stays open underneath).
      (host click_at "#files tree_row" 8 9 @0)
      (host expect shown "#files tree_row" "false" @3))
    (expect-text (css "#sel") "sel src/ui/view.roc +src+src/ui-src")
    ; Model-owned expansion of a 300-row tree (d1 open): 102 rows shown, culled.
    (only dvui-walk
      (host expect walked_max "#big" 20)
      (host expect shown "#big tree_row" "false" @1)
      (host expect shown "#big tree_row" "true" @4)
      (host click_at "#big tree_row" 8 9 @0)
      (host expect model "opened: [\"d1\", \"d0\"]")
      (host expect shown "#big tree_row" "true" @1)
      (host expect walked_max "#big" 20)
      (host scroll "#big" 2000)
      (host expect walked_max "#big" 20))
    (expect-law)
    ;
    ; Color picker, range slider, toggle switch.
    (click (css "#go_pickers"))
    (expect-text (css "#picked") "#2864dcff 20..80 off")
    (only dvui-walk
      (host fire "#cp" change "#ff000080")
      (host expect dispatched "change color_picker#cp #ff000080"))
    (expect-text (css "#picked") "#ff000080 20..80 off")
    (only dvui-walk (host range "#rg" 30 70))
    (expect-text (css "#picked") "#ff000080 30..70 off")
    (only dvui-walk (host toggle "#sw"))
    (expect-text (css "#picked") "#ff000080 30..70 on")
    (only dvui-walk (host expect rects "tests/dvui/goldens/widgets3-pickers.rects"))
    ;
    ; Flow justify End, Between, Evenly (lines measured by the host), and a wrapping flow.
    (click (css "#go_flows"))
    (only dvui-walk (host expect rects "tests/dvui/goldens/widgets3-flows.rects"))
    ;
    ; Tables: drag a header border (host widths; a model's widths), per-column alignment.
    (click (css "#go_table"))
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/widgets3-table.rects")
      (host drag "#hostcols th" -3 8 137 8 @1)
      (host expect rects "tests/dvui/goldens/widgets3-table-resized.rects")
      (host drag "#modelcols th" -3 8 57 8 @0))
    (expect-text (css "#widths") "60")
    (expect-law)))
