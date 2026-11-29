; Converted from tests/dvui/scripts/css.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). CSS M1 (tests/dvui/apps/css.roc, docs/gpu/styling-css.md):
; stylesheets, inline CSS, layers, nesting, custom properties and the invalidation table (4.8)
; through DVUI. Goldens in tests/dvui/goldens/css*.{rects,styles}.
(test "DVUI scripts/css"
  (setup
    (app "tests/dvui/apps/css.roc" dvui)
    (hosts dvui-walk))
  (steps
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/css.rects")
      (host expect styles "tests/dvui/goldens/css.styles")
      (host cascade "#title")
      (host cascade "#card")
      (host cascade "#accent"))
    ; A sheet from the model (`stylesheet_of`): parsed again, the window restyled.
    (click (css "#swap"))
    ; Labels (C4e): `.writes("/extra")` wakes the two sheets of the window, not the page or the list (5 before).
    (expect-calls 2)
    (only dvui-walk (host expect styles "tests/dvui/goldens/css-swap.styles"))
    (click (css "#swap"))
    (pointer-move (css "#title"))
    (only dvui-walk (host expect styles "tests/dvui/goldens/css.styles"))
    ; `class_of` on the page: the page restyles; its colors reach the children in the walk.
    (click (css "#dark"))
    (only dvui-walk (host expect styles "tests/dvui/goldens/css-dark-class.styles"))
    (click (css "#dark"))
    ; `#chk:checked + .after`: the flag restyles the checkbox's siblings.
    (only dvui-walk
      (host toggle "#chk")
      (host expect styles "tests/dvui/goldens/css-checked.styles")
      (host toggle "#chk"))
    ; `.card:hover` is sampled: the hover look with no cascade.
    (pointer-move (css "#card"))
    (only dvui-walk
      (host expect restyles 0)
      (host expect styles "tests/dvui/goldens/css-hover.styles"))
    (pointer-move (css "#title"))
    ; Media: the color scheme, then a width breakpoint (`@media (width >= 600px)` nested in `.bar`).
    (scheme dark)
    (only dvui-walk (host expect styles "tests/dvui/goldens/css-scheme-dark.styles"))
    (scheme light)
    (only dvui-walk
      (host resize 640 640)
      (host expect rects "tests/dvui/goldens/css-wide.rects")
      (host resize 480 640)
      (host expect rects "tests/dvui/goldens/css.rects")
      ; Diagnostics: an unsupported winner, an approximation, an unknown Tailwind-like class
      ; (each once).
      (host checks "css: \"font-weight: 500\" on <label#badlabel.bad.bg-teal-450>: approximated: drawn regular (DVUI has two weights) (stylesheet1:19:29)\ncss: \"letter-spacing: 2px\" on <label#badlabel.bad.bg-teal-450>: unsupported: letter-spacing is not drawn on the desktop yet (stylesheet1:19:8)\ncss: class \"bg-teal-450\" on <label#badlabel.bad.bg-teal-450> is in no stylesheet"))
    (click (css "#bad"))
    (click (css "#bad"))
    ; Mounting one label in a window whose sheet has a sibling combinator (`+`): its siblings
    ; and their subtrees restyle (4.8, structure row).
    (click (css "#bad"))
    (only dvui-walk (host expect restyles 26))
    ; 10,000 rows mounted with a sibling combinator in the window's sheets: no sharing.
    (click (css "#more"))
    (only dvui-walk (host css_stats))
    ; The same restyle with sharing (the `+` sheet gone): one cascade per distinct style.
    (click (css "#nosib"))
    (only dvui-walk (host css_stats))
    (expect-count (css "row.item") 10000)
    (expect-law)))
