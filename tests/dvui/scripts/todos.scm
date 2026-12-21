; Converted from tests/dvui/scripts/todos.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Todos (examples/dvui/todos_l3/todos.roc) through the engine (phase
; 7): adds, toggles, keyed removes, the theme hole. The law is checked after every event.
(test "DVUI scripts/todos"
  (setup
    (app "examples/dvui/todos_l3/todos.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
    (expect-count (css "row.todo") 0)
    (expect-text (css "label") "0 left")
    ; Hole calls per step (holes and keys holes). The labels (C4b) make them fewer than
    ; TestHost's evals (tests/unit/dvui/Todos.roc), which has no read sets.
    ; Typing writes `draft`: only the input's value hole runs (4 before the labels).
    (fill (css "#new") "milk")
    (expect-calls 1)
    (expect-attr (css "#new") "value" "milk")
    ; `.keeps_items()` submit: the list reconciles, the kept items are not refreshed.
    (press "Enter")
    (expect-calls 7)
    (expect-count (css "row.todo") 1)
    (expect-attr (css "#new") "value" "")
    (fill (css "#new") "eggs")
    (only dvui dvui-walk (host submit "#new"))
    (expect-calls 7)
    (fill (css "#new") "bread")
    (press "Enter")
    (fill (css "#new") "  ")
    (press "Enter")
    (expect-count (css "row.todo") 3)
    (expect-text (css "row.todo label" :nth 1) "eggs")
    (expect-text (css "label" :nth 3) "3 left")
    (expect-attr (css "window") "title" "Todos (3)")
    (expect-blocks 4)
    ; An item write: the item's holes and the holes that read `todos` (not the value hole).
    (only dvui dvui-walk (host toggle "row.todo checkbox" @0))
    (expect-calls 6)
    (expect-checked (css "row.todo checkbox" :nth 0) true)
    (expect-text (css "label" :nth 3) "2 left")
    (expect-attr (css "window") "title" "Todos (2)")
    (only dvui dvui-walk
      (host toggle "row.todo checkbox" @2)
      (host toggle "row.todo checkbox" @0))
    (expect-attr (css "window") "title" "Todos (2)")
    ; Keyed removes: the middle, then the first, then add again.
    (click (css "row.todo button.remove" :nth 1))
    (expect-calls 4)
    (expect-count (css "row.todo") 2)
    (expect-text (css "row.todo label" :nth 1) "bread")
    (click (css "row.todo button.remove" :nth 0))
    (expect-count (css "row.todo") 1)
    (expect-checked (css "row.todo checkbox") true)
    (fill (css "#new") "tea")
    (press "Enter")
    (expect-text (css "row.todo label" :nth 0) "bread")
    (expect-text (css "row.todo label" :nth 1) "tea")
    (expect-attr (css "window") "title" "Todos (1)")
    ; The theme hole switches the window's tokens: every role of `Theme.light`/`Theme.dark`,
    ; derived in Roc.
    (expect-attr (css "window") "theme" "surface=#ffffffff;surface_subtle=#e7e7e7ff;surface_inverse=#626262ff;text=#141414ff;text_muted=#797979ff;text_inverse=#ffffffff;border=#c4c4c4ff;control=#dbdbdbff;control_text=#141414ff;focus=#2864dcff;selection=#b3c8f2ff;primary=#2864dcff;primary_text=#ffffffff;primary_weak=#d8e3f8ff;primary_strong=#255bc7ff;success=#12664fff;success_text=#ffffffff;warning=#b77e33ff;warning_text=#141414ff;danger=#c3423fff;danger_text=#ffffffff;surface_hover=#ecececff;surface_press=#dadadaff;control_hover=#c3c3c3ff;control_press=#acacacff;primary_hover=#2457bcff;primary_press=#214a9dff;danger_hover=#a73a38ff;danger_press=#8c3331ff")
    (click (css "#theme"))
    ; The theme button writes `dark`: the window's title and theme holes, not the list or footer.
    (expect-calls 2)
    (expect-attr (css "window") "theme" "surface=#18181cff;surface_subtle=#2d2d30ff;surface_inverse=#a1a1a2ff;text=#e6e6e6ff;text_muted=#8d8d8eff;text_inverse=#18181cff;border=#4b4b4eff;control=#36363aff;control_text=#e6e6e6ff;focus=#5a96ffff;selection=#2f446cff;primary=#5a96ffff;primary_text=#18181cff;primary_weak=#232e44ff;primary_strong=#689efcff;success=#12664fff;success_text=#e6e6e6ff;warning=#ffc14eff;warning_text=#18181cff;danger=#c3423fff;danger_text=#e6e6e6ff;surface_hover=#28282bff;surface_press=#38383bff;control_hover=#4a4a4eff;control_press=#5f5f62ff;primary_hover=#6fa2fbff;primary_press=#85aff7ff;danger_hover=#a83b39ff;danger_press=#8d3434ff")
    (click (css "#theme"))
    (click (css "button.remove" :nth 0))
    (click (css "button.remove" :nth 0))
    (expect-count (css "row.todo") 0)
    (expect-blocks 1)
    (expect-law)))
