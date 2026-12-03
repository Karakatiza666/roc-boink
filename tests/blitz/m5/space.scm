; Converted from tests/blitz/m5/space.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Patch 0009, the Space path (keyboard activation,
; platforms/blitz/patches/blitz): on forms.roc, Space activates a focused button, checkbox
; or radio button on its keyup when its keydown was on the same element, through the click's
; default action (toggle, check); not with Ctrl, and not when the focus moved between the
; keydown and the keyup. The Enter path is covered by m5/ui-menu and m5/ui-dialog.  A button:
; the pointer gives it the focus (0003), then Space clicks it.
(test "Blitz m5/space"
  (setup
    (app "tests/blitz/m3/forms.roc")
    (hosts blitz))
  (steps
    (click (css "#inc"))
    (expect-text (css "#count") "count 1")
    (expect-focused (css "#inc"))
    (press "Space")
    (expect-text (css "#count") "count 2")
    (press "Control+Space")
    (expect-text (css "#count") "count 2")
    ; A checkbox: Space toggles it (and its `change` fires, 0002); Ctrl+Space does not.
    (click (css "#agree"))
    (expect-checked (css "#agree") true)
    (press "Space")
    (expect-checked (css "#agree") false)
    (press "Control+Space")
    (expect-checked (css "#agree") false)
    ; Keydown on the checkbox, the focus moves to the next button, keyup there: no activation.
    (only blitz (host keydown Space))
    (press "Tab")
    (expect-focused (css "#inner"))
    (only blitz (host keyup Space))
    (expect-checked (css "#agree") false)
    (expect-text (css "#clicks") "row 0 inner 0")
    ; A button inside a clickable card: Space clicks it, the click bubbles.
    (press "Space")
    (expect-text (css "#clicks") "row 1 inner 1")
    ; Radio buttons: Space checks the focused one; Ctrl+Space does not. (Tab leaves a group at
    ; once and the arrows check what they reach, patch 0062: the focus moves to the unchecked one
    ; as the a11y Focus action moves it.)
    (click (css "#red"))
    (expect-checked (css "#red") true)
    (focus (css "#green"))
    (expect-focused (css "#green"))
    (press "Control+Space")
    (expect-checked (css "#green") false)
    (expect-checked (css "#red") true)
    (press "Space")
    (expect-checked (css "#green") true)
    (expect-checked (css "#red") false)
    (expect-text (css "#color") "green")
    (expect-text (css "#log") "agree true|agree false|red true|green true")
    (expect-law)))
