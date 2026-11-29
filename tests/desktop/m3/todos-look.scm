; Converted from tests/desktop/m3/todos-look.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: the DVUI todos-look and todos-tw intents
; (tests/dvui/scripts/todos-look.scm) on a real Blitz document (examples/desktop/todos.roc,
; Tailwind v4): the remove button is invisible until its row is hovered
; (`group-hover:opacity-100`), a done item is struck through, the dark theme (a class: the
; preset's colours declared again under `.dark`); pixel goldens, light and dark.
(test "Desktop m3/todos-look"
  (setup
    (app "examples/desktop/todos.roc")
    (hosts desktop))
  (steps
    (only desktop (host type "#new" "milk"))
    (press "Enter")
    (only desktop (host type "#new" "eggs"))
    (press "Enter")
    (only desktop (host toggle "#list input" @1))
    (expect-css (css "#list button.remove" :nth 0) opacity "0")
    (pointer-move (css "#list > div" :nth 0))
    (expect-css (css "#list button.remove" :nth 0) opacity "1")
    (expect-css (css "#list span" :nth 1) text-decoration-line "line-through")
    (only desktop (host expect pixels "tests/desktop/m3/goldens/todos-light.png"))
    (click (css "#theme"))
    (only desktop (host expect pixels "tests/desktop/m3/goldens/todos-dark.png"))
    (expect-law)))
