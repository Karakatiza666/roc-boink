; Converted from tests/blitz/queue/scheme.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Desktop work queue Q6a (docs/gpu/blitz-design.md 12):
; examples/blitz/todos_l3/todos.roc follows the system colour scheme (Media Queries 5
; `prefers-color-scheme`; in a window the XDG desktop portal's `color-scheme`,
; platforms/blitz/host/src/portal.rs, tested for real in tests/blitz/theme). Here the
; harness sets the scheme (`scheme`, as the window loop does for the portal's answer): dark
; without the Theme button, light again, and the button still forces dark under a light
; system. The field is Tailwind's `dark:bg-slate-800`, whose `dark` variant now also matches
; the dark scheme (examples/blitz/todos_l3/todos.css). Q6b M4 (docs/COLOR_SCHEME_DESIGN.md): the
; Theme label shows the system's scheme from `Html.on_scheme` (one `sub media` turn at mount
; and one for each change), or "dark" when the button forces it.
(test "Blitz queue/scheme"
  (setup
    (app "examples/blitz/todos_l3/todos.roc")
    (hosts blitz))
  (steps
    (expect-text (css "#theme") "Theme: system (light)")
    (expect-css (css "div.h-screen") background-color "rgb(255, 255, 255)")
    (scheme dark)
    (expect-text (css "#theme") "Theme: system (dark)")
    (expect-css (css "div.h-screen") background-color "rgb(24, 24, 28)")
    (expect-css (css "div.h-screen") color "rgb(230, 230, 230)")
    (expect-css (css "#new") background-color "oklch(0.279 0.041 260.031)")
    (only blitz (host expect pixels "tests/blitz/queue/goldens/todos-system-dark.png"))
    (scheme light)
    (expect-text (css "#theme") "Theme: system (light)")
    (expect-css (css "div.h-screen") background-color "rgb(255, 255, 255)")
    (click (css "#theme"))
    (expect-text (css "#theme") "Theme: dark")
    (expect-css (css "div.h-screen") background-color "rgb(24, 24, 28)")
    (scheme dark)
    (expect-text (css "#theme") "Theme: dark")
    (click (css "#theme"))
    (expect-text (css "#theme") "Theme: system (dark)")
    (expect-law)))
