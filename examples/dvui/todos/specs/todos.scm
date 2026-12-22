; Converted from examples/dvui/todos/todos.txt by scripts/spec-from-txt.py dvui
; (docs/DVUI_PARITY_DESIGN.md row DV14): the todo list template (Todos.boink), built by boink.
; The todo list template (examples/dvui/todos/Todos.boink): the steps and the expects of
; tests/dvui/scripts/todos.txt (examples/dvui/todos_l3/todos.roc). The law is checked after
; every event.
(test "DVUI template todos"
  (setup
    (app "examples/dvui/todos/app.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
    (expect-count (css "row.todo") 0)
    (expect-text (css "label") "0 left")
    ; Hole calls after each event (holes and keys holes; mount not counted). boink writes label
    ; scopes into the view (step DL, docs/dvui/TEMPLATES.md): typing runs the value hole (1); an
    ; add writes all: the title, theme, value and footer holes, the keys hole and the new item's
    ; 2 holes (7; an empty title: 5); a toggle the title and theme holes (they share the
    ; window's set), the footer and the item's checkbox hole (4: the item's `{todo.title}` reads
    ; `/todos.title` alone, which the write of `todos[].done` does not meet, AW13); a remove the
    ; title, theme, footer and keys holes (4); the theme button the window's 2 holes (2). Total
    ; 70 in 19 events; Dvui.roc (tests/dvui/scripts/todos.txt) 76.
    (fill (css "#new") "milk")
    (expect-calls 1)
    (expect-attr (css "#new") "value" "milk")
    (press "Enter")
    (expect-calls 7)
    (expect-count (css "row.todo") 1)
    (expect-attr (css "#new") "value" "")
    (fill (css "#new") "eggs")
    (expect-calls 1)
    (only dvui dvui-walk (host submit "#new"))
    (expect-calls 7)
    (fill (css "#new") "bread")
    (expect-calls 1)
    (press "Enter")
    (expect-calls 7)
    (fill (css "#new") "  ")
    (expect-calls 1)
    (press "Enter")
    (expect-calls 5)
    (expect-count (css "row.todo") 3)
    (expect-text (css "row.todo label" :nth 1) "eggs")
    (expect-text (css "label" :nth 3) "3 left")
    (expect-attr (css "window") "title" "Todos (3)")
    (expect-blocks 4)
    (only dvui dvui-walk (host toggle "row.todo checkbox" @0))
    (expect-calls 4)
    (expect-checked (css "row.todo checkbox" :nth 0) true)
    (expect-text (css "label" :nth 3) "2 left")
    (expect-attr (css "window") "title" "Todos (2)")
    (only dvui dvui-walk (host toggle "row.todo checkbox" @2))
    (expect-calls 4)
    (only dvui dvui-walk (host toggle "row.todo checkbox" @0))
    (expect-calls 4)
    (expect-attr (css "window") "title" "Todos (2)")
    ; Keyed removes: the middle, then the first, then add again.
    (click (css "row.todo button.remove" :nth 1))
    (expect-calls 4)
    (expect-count (css "row.todo") 2)
    (expect-text (css "row.todo label" :nth 1) "bread")
    (click (css "row.todo button.remove" :nth 0))
    (expect-calls 4)
    (expect-count (css "row.todo") 1)
    (expect-checked (css "row.todo checkbox") true)
    (fill (css "#new") "tea")
    (expect-calls 1)
    (press "Enter")
    (expect-calls 7)
    (expect-text (css "row.todo label" :nth 0) "bread")
    (expect-text (css "row.todo label" :nth 1) "tea")
    (expect-attr (css "window") "title" "Todos (1)")
    ; The theme hole switches the window's tokens: every role of `Theme.light`/`Theme.dark`,
    ; derived in Roc.
    (expect-attr (css "window") "theme" "surface=#ffffffff;surface_subtle=#e7e7e7ff;surface_inverse=#626262ff;text=#141414ff;text_muted=#797979ff;text_inverse=#ffffffff;border=#c4c4c4ff;control=#dbdbdbff;control_text=#141414ff;focus=#2864dcff;selection=#b3c8f2ff;primary=#2864dcff;primary_text=#ffffffff;primary_weak=#d8e3f8ff;primary_strong=#255bc7ff;success=#12664fff;success_text=#ffffffff;warning=#b77e33ff;warning_text=#141414ff;danger=#c3423fff;danger_text=#ffffffff;surface_hover=#ecececff;surface_press=#dadadaff;control_hover=#c3c3c3ff;control_press=#acacacff;primary_hover=#2457bcff;primary_press=#214a9dff;danger_hover=#a73a38ff;danger_press=#8c3331ff")
    (click (css "#theme"))
    (expect-calls 2)
    (expect-attr (css "window") "theme" "surface=#18181cff;surface_subtle=#2d2d30ff;surface_inverse=#a1a1a2ff;text=#e6e6e6ff;text_muted=#8d8d8eff;text_inverse=#18181cff;border=#4b4b4eff;control=#36363aff;control_text=#e6e6e6ff;focus=#5a96ffff;selection=#2f446cff;primary=#5a96ffff;primary_text=#18181cff;primary_weak=#232e44ff;primary_strong=#689efcff;success=#12664fff;success_text=#e6e6e6ff;warning=#ffc14eff;warning_text=#18181cff;danger=#c3423fff;danger_text=#e6e6e6ff;surface_hover=#28282bff;surface_press=#38383bff;control_hover=#4a4a4eff;control_press=#5f5f62ff;primary_hover=#6fa2fbff;primary_press=#85aff7ff;danger_hover=#a83b39ff;danger_press=#8d3434ff")
    (click (css "#theme"))
    (expect-calls 2)
    (click (css "button.remove" :nth 0))
    (expect-calls 4)
    (click (css "button.remove" :nth 0))
    (expect-calls 4)
    (expect-count (css "row.todo") 0)
    (expect-blocks 1)
    (expect-law)))
