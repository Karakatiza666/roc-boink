; Converted from tests/dvui/scripts/todos-tw.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). CSS M2: examples/dvui/tailwind_l3/todos.roc, styled by
; Tailwind v4 classes through the general CSS path (tw.css, generated from app.css by the
; Tailwind CLI).
(test "DVUI scripts/todos-tw"
  (setup
    (app "examples/dvui/tailwind_l3/todos.roc" dvui)
    (hosts dvui-walk))
  (steps
    (fill (css "#new") "milk")
    (press "Enter")
    (fill (css "#new") "eggs")
    (press "Enter")
    (fill (css "#new") "bread")
    (press "Enter")
    (only dvui-walk (host toggle "row checkbox" @1))
    (pointer-move (css "row.group" :nth 0))
    (only dvui-walk (host expect styles "tests/dvui/goldens/todos-tw.styles"))
    (expect-law)))
