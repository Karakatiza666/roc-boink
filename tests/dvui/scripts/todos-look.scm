; Converted from tests/dvui/scripts/todos-look.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). The look of examples/dvui/todos_l3/todos.roc (typed props) as
; goldens: border rects and the style facts DVUI got, light, with the pointer over a row, and
; dark. The same script runs tests/dvui/apps/todos_css.roc (the same view styled by
; `Dvui.style("...")` and a stylesheet, CSS M1), and with BOINK_CSS_FULL=1 (every node through
; the full cascade): all three must give these goldens byte for byte.
(test "DVUI scripts/todos-look"
  (setup
    (app "examples/dvui/todos_l3/todos.roc" dvui)
    (hosts dvui-walk))
  (steps
    (fill (css "#new") "milk")
    (press "Enter")
    (fill (css "#new") "eggs")
    (press "Enter")
    (fill (css "#new") "bread")
    (press "Enter")
    (only dvui-walk (host toggle "row.todo checkbox" @1))
    (expect-count (css "row.todo") 3)
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/todos.rects")
      (host expect styles "tests/dvui/goldens/todos.styles"))
    (pointer-move (css "row.todo" :nth 0))
    (only dvui-walk (host expect styles "tests/dvui/goldens/todos-hover.styles"))
    (click (css "#theme"))
    (only dvui-walk (host expect styles "tests/dvui/goldens/todos-dark.styles"))
    (click (css "row.todo button.remove" :nth 0))
    (expect-count (css "row.todo") 2)
    (only dvui-walk (host expect rects "tests/dvui/goldens/todos-removed.rects"))
    (expect-law)
    ; CSS M1: a hover runs no cascade (the `:hover` look is sampled into hover props).
    (pointer-move (css "row.todo" :nth 1))
    (only dvui-walk (host expect restyles 0))))
