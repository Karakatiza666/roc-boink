; Converted from tests/dvui/scripts/tailwind.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). CSS M2: tests/dvui/tailwind/kitchen.roc, a wide sample of
; Tailwind v4 utilities and variants through the general CSS path: spacing, sizes, flex, text,
; the palette (oklch), opacity modifiers (color-mix), arbitrary values, theme roles, borders,
; radii, shadows, rings, opacity, states, `peer-checked:`, the class-driven dark variant,
; breakpoints.
(test "DVUI scripts/tailwind"
  (setup
    (app "tests/dvui/tailwind/kitchen.roc" dvui)
    (hosts dvui-walk))
  (steps
    (only dvui-walk
      (host expect styles "tests/dvui/goldens/tailwind.styles")
      ; `peer-checked:` restyles the later sibling when the checkbox changes.
      (host toggle "#peer"))
    (expect-checked (css "#peer") true)
    (only dvui-walk (host expect styles "tests/dvui/goldens/tailwind-peer.styles"))
    (pointer-move (css "#btn"))
    (only dvui-walk (host expect styles "tests/dvui/goldens/tailwind-hover.styles"))
    (click (css "#dark"))
    (only dvui-walk (host expect styles "tests/dvui/goldens/tailwind-dark.styles"))
    (click (css "#dark"))
    ; The approximated and unsupported utilities (docs/gpu/styling-css.md 8): exactly these
    ; check lines, once each.
    (only dvui-walk (host checks "css: \"font-weight: var(--font-weight-light)\" on <label#xs.text-xs.font-light>: approximated: drawn regular (DVUI has two weights) (stylesheet1:511:5)\ncss: \"font-weight: var(--font-weight-medium)\" on <label#base.text-base.font-medium.leading-tight>: approximated: drawn regular (DVUI has two weights) (stylesheet1:515:5)\ncss: \"font-weight: var(--font-weight-semibold)\" on <label#lg.text-lg.font-semibold.italic.underline>: approximated: drawn bold (DVUI has two weights) (stylesheet1:519:5)\ncss: \"letter-spacing: var(--tracking-wide)\" on <label#upper.uppercase.tracking-wide>: unsupported: letter-spacing is not drawn on the desktop yet (stylesheet1:523:5)\ncss: \"text-transform: uppercase\" on <label#upper.uppercase.tracking-wide>: unsupported: text-transform is not drawn on the desktop yet (stylesheet1:553:5)\ncss: \"rotate: 45deg\" on <label#rotate.rotate-45.scale-95>: unsupported: transform is not drawn on the desktop yet (stylesheet1:273:5)\ncss: \"background-image: linear-gradient(var(--tw-gradient-stops))\" on <label#gradient.bg-linear-to-r.from-sky-500.to-indigo-500>: approximated: background images and gradients are drawn from M4 (stylesheet1:426:5)\ncss: \"backdrop-filter: var(--tw-backdrop-blur,  ) var(--tw-backdrop-brightness,  ) var(--tw-backdrop-contrast,  ) var(--tw-backdrop-grayscale,  ) var(--tw-backdrop-hue-rotate,  ) var(--tw-backdrop-invert,  ) var(--tw-backdrop-opacity,  ) var(--tw-backdrop-saturate,  ) var(--tw-backdrop-sepia,  )\" on <label#blur.backdrop-blur>: unsupported: backdrop-filter is not drawn on the desktop yet (stylesheet1:607:5)\ncss: \"animation: var(--animate-spin)\" on <label#spin.animate-spin>: unsupported: animation is not drawn on the desktop yet (stylesheet1:279:5)\ncss: \"-webkit-line-clamp: 2\" on <label#clamp.line-clamp-2.overflow-hidden>: unsupported: line-clamp is not drawn on the desktop yet (stylesheet1:215:5)\ncss: \"border: 0 solid\" on <label#dashed.border-dashed.border-b-2>: approximated: per-side border widths are drawn as one width on every side (M3) (stylesheet1:61:5)\ncss: \"border-style: dashed\" on <label#dashed.border-dashed.border-b-2>: approximated: drawn solid (stylesheet1:373:5)\ncss: \"border-top-width: calc(1px * var(--tw-divide-y-reverse))\" on <label.first:pt-0.odd:bg-slate-50>: approximated: per-side border widths are drawn as one width on every side (M3) (stylesheet1:327:5)"))
    (click (css "#more"))
    (expect-count (css "#upper") 1)
    (expect-law)))
