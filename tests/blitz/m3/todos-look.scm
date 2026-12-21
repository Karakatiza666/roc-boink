; Converted from tests/blitz/m3/todos-look.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: the DVUI todos-look and todos-tw intents
; (tests/dvui/scripts/todos-look.scm) on a real Blitz document (examples/blitz/todos_l3/todos.roc,
; Tailwind v4): the remove button is invisible until its row is hovered
; (`group-hover:opacity-100`), a done item is struck through, the dark theme (a class: the
; preset's colours declared again under `.dark`); pixel goldens, light and dark.
(test "Blitz m3/todos-look"
  (setup
    (app "examples/blitz/todos_l3/todos.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#new" "milk"))
    (press "Enter")
    (only blitz (host type "#new" "eggs"))
    (press "Enter")
    (only blitz (host toggle "#list input" @1))
    (expect-css (css "#list button.remove" :nth 0) opacity "0")
    (pointer-move (css "#list > div" :nth 0))
    (expect-css (css "#list button.remove" :nth 0) opacity "1")
    (expect-css (css "#list span" :nth 1) text-decoration-line "line-through")
    (only blitz (host expect pixels "tests/blitz/m3/goldens/todos-light.png"))
    (click (css "#theme"))
    (only blitz (host expect pixels "tests/blitz/m3/goldens/todos-dark.png"))
    (expect-law)))
