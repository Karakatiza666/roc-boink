; Converted from tests/desktop/m3/todos.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: the DVUI window todos intents
; (tests/dvui/window/todos.txt and scripts/todos.txt) on a real Blitz document
; (examples/desktop/todos.roc): adds with Enter (Blitz's implicit submission, patch 0001),
; blank titles ignored, toggles (Blitz's `change`, patch 0002), keyed removes, the window
; title follows the model; rect goldens.
(test "Desktop m3/todos"
  (setup
    (app "examples/desktop/todos.roc")
    (hosts desktop))
  (steps
    (expect-count (css "#list > div") 0)
    (expect-text (css "#left") "0 left")
    (expect-document-title "Todos (0)")
    (only desktop (host type "#new" "milk"))
    (expect-attr (css "#new") "value" "milk")
    (press "Enter")
    (expect-count (css "#list > div") 1)
    (expect-value (css "#new") "")
    (only desktop
      (host type "#new" "eggs")
      (host submit "#new")
      (host type "#new" "bread"))
    (press "Enter")
    ; The allocation gate (tests/desktop/alloc_limits.txt): the add of a third todo.
    (only desktop
      (host allocs add)
      (host type "#new" "  "))
    (press "Enter")
    (expect-count (css "#list > div") 3)
    (only desktop (host expect texts "#list span" "milk" "eggs" "bread"))
    (expect-text (css "#left") "3 left")
    (expect-document-title "Todos (3)")
    (only desktop
      (host toggle "#list input" @0)
      (host allocs toggle))
    (expect-checked (css "#list input" :nth 0) true)
    (expect-text (css "#left") "2 left")
    (expect-document-title "Todos (2)")
    (only desktop
      (host toggle "#list input" @2)
      (host toggle "#list input" @0)
      (host expect texts "#list span" "milk" "eggs" "bread")
      (host expect rects "tests/desktop/m3/goldens/todos.rects"))
    (pointer-move (css "#list > div" :nth 1))
    (click (css "#list button.remove" :nth 1))
    (only desktop (host allocs remove))
    (expect-count (css "#list > div") 2)
    (only desktop (host expect texts "#list span" "milk" "bread"))
    (pointer-move (css "#list > div" :nth 0))
    (click (css "#list button.remove" :nth 0))
    (expect-count (css "#list > div") 1)
    (expect-checked (css "#list input") true)
    (only desktop (host type "#new" "tea"))
    (press "Enter")
    (only desktop (host expect texts "#list span" "bread" "tea"))
    (expect-document-title "Todos (1)")
    ; The removes slide the todos after them up (FLIP, 400 ms, step A10): the rects after the motion.
    (advance 400)
    (only desktop (host expect rects "tests/desktop/m3/goldens/todos-removed.rects"))
    (expect-law)))
