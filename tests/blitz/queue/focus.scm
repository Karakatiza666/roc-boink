; Converted from tests/blitz/queue/focus.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Blitz queue/focus"
  (setup
    (app "tests/blitz/queue/focus.roc")
    (hosts blitz))
  (steps
    (size 400 300)
    ; Desktop work queue Q3a and Q3b (docs/gpu/blitz-design.md 12): the HTML focusing steps do
    ; nothing for a target that is not a focusable area, so `Ctx.focus!` on a disabled control
    ; leaves the focus where it is (Blitz patch 0031); a `tabindex="-1"` element takes it. A
    ; field disabled while it has the focus loses it, with `blur`: HTML's focus fixup (0032).
    (click (css "#focus-off"))
    (expect-focused (css "#focus-off"))
    (click (css "#focus-box"))
    (expect-focused (css "#box"))
    ; Enter in the field commits its value (`change`) and disables it (the model's `off`) while
    ; it has the focus. The fixup's `blur` comes after the events already queued, with the
    ; update (no later input event needed: only the key's down is sent).
    (only blitz (host type "#field" "ab"))
    (expect-focused (css "#field"))
    (only blitz
      (host keydown Enter)
      (host expect nofocus))
    (expect-attr (css "#field") "disabled" "")
    (expect-text (css "#log") "enter|change ab|blur")
    (only blitz (host keyup Enter))
    ; Focus from code refuses the disabled field; enabled again, it takes the focus.
    (click (css "#focus-field"))
    (expect-focused (css "#focus-field"))
    (click (css "#enable"))
    (click (css "#focus-field"))
    (expect-focused (css "#field"))
    (expect-law)))
