; Converted from tests/dvui/scripts/styled.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Status styles (tests/dvui/apps/styled.roc, the Dvui rework)
; through DVUI. Regenerate the goldens after an intended change with BOINK_GOLDEN_WRITE=1,
; then review the diff. Disabled: #go draws its `disabled:` look (control fill, muted text),
; not grayed; #plain is grayed (alpha); #mark has its custom token fill.
(test "DVUI scripts/styled"
  (setup
    (app "tests/dvui/apps/styled.roc" dvui)
    (hosts dvui-walk))
  (steps
    (expect-attr (css "#go") "disabled" "")
    (only dvui-walk
      (host expect styles "tests/dvui/goldens/styled-disabled.styles")
      ; Enabled: the base look (primary fill, primary text).
      (host toggle "#on")
      (host expect styles "tests/dvui/goldens/styled-enabled.styles"))
    ; A click flips the hole to `Default`: "" clears the fill.
    (click (css "#go"))
    (only dvui-walk
      (host expect styles "tests/dvui/goldens/styled-unmarked.styles")
      (host expect restyled 1))
    (expect-law)))
