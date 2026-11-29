; Converted from tests/dvui/scripts/layout.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Props, layout and styling through DVUI (phase 9;
; tests/dvui/apps/layout.roc, 640x480). Each page is compared with golden files in
; tests/dvui/goldens/: border rects of every walked node after DVUI settled (`expect rects`)
; and the style facts DVUI got (`expect styles`). Regenerate after an intended change: run the
; app with BOINK_GOLDEN_WRITE=1 in DVUI's src/fonts directory (the font_face path is
; relative), then review the diff. Needs the DVUI driver (`zig build dvui-test-walk -Ddvui`).
; The first window's theme tokens became the DVUI theme once.
(test "DVUI scripts/layout"
  (setup
    (app "tests/dvui/apps/layout.roc" dvui)
    (hosts dvui-walk))
  (steps
    (only dvui-walk
      (host expect themes 1)
      ; column: border-box Px sizes, Fill, align_self, align, min/max, pad_each, a spacer, gap.
      (host expect rects "tests/dvui/goldens/layout-column.rects")
      (host expect styles "tests/dvui/goldens/layout-column.styles"))
    ; row: the five justify modes, equal with a gap, a Fill child, cross-axis align.
    (click (css "#go_row"))
    (only dvui-walk (host expect rects "tests/dvui/goldens/layout-row.rects"))
    ; flow: wrapping with a gap; a centered flow.
    (click (css "#go_flow"))
    (only dvui-walk (host expect rects "tests/dvui/goldens/layout-flow.rects"))
    ; stack: nine anchors over a Fill child.
    (click (css "#go_stack"))
    (only dvui-walk (host expect rects "tests/dvui/goldens/layout-stack.rects"))
    ; grid: 3 equal columns with a gap, a padded last row; a centered 2-column grid.
    (click (css "#go_grid"))
    (only dvui-walk (host expect rects "tests/dvui/goldens/layout-grid.rects"))
    ; text: inherited fg and size, weights, italic, families (built-in and font_face), wraps.
    (click (css "#go_text"))
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/layout-text.rects")
      (host expect styles "tests/dvui/goldens/layout-text.styles"))
    ; style: tokens, rgb, border, radius, shadow, opacity, state props, inputs.
    (click (css "#go_style"))
    (expect-focused (css "#name"))
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/layout-style.rects")
      (host expect styles "tests/dvui/goldens/layout-style.styles"))
    ; A clickable container with hover, pressed and focused styles.
    (click (css "#clickable"))
    (expect-text (css "#clicks") "clicks 1")
    ; A theme switch: one hole; a new DVUI theme; only the nodes colored by tokens change.
    ; (The first click also moves the pointer off #clickable and focuses #theme: host
    ; state, so the count is checked on the second and third switch.) The 5: #card (bg, fg,
    ; border by tokens), #on_card (its inherited token fg), #theme (its focused:border is
    ; @primary), the text in #theme (DVUI's control text of the theme) and the separator
    ; (the seed themes derive `border`, so it differs between them).
    (click (css "#theme"))
    (expect-text (css "#mode") "dark")
    (only dvui-walk
      (host expect themes 2)
      (host expect styles "tests/dvui/goldens/layout-style-dark.styles"))
    (click (css "#theme"))
    (expect-text (css "#mode") "light")
    (only dvui-walk
      (host expect themes 3)
      (host expect restyled 5))
    (click (css "#theme"))
    (only dvui-walk
      (host expect themes 4)
      (host expect restyled 5))
    (expect-law)
    ; Bad props: one check line each, when the page mounts (a negative test).
    (only dvui-walk (host checks "<label>: unknown prop hover:pad\n<label> opacity: bad value \"150\"\n<label>: unknown prop pressed:width\n<label> font: bad value \"\""))
    (click (css "#go_bad"))
    (expect-count (css "#b1") 1)
    (click (css "#go_column"))
    (only dvui-walk (host expect rects "tests/dvui/goldens/layout-column.rects"))))
