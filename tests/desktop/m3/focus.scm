; Converted from tests/desktop/m3/focus.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: focus, blur and change in browser order on a
; real Blitz document (forms.roc). The focus moves in pointerdown's default action (patch
; 0003), as browsers move it on mousedown: after the button's `pointerdown` handler, before
; its `click`; the field's `change` (patch 0002) comes before its `blur`. (The field's `focus`
; handler also gets "false" on blur: the router's DVUI meaning.) A click on a label focuses
; its field; a press on a non-focusable area clears the focus; Tab moves it.
(test "Desktop m3/focus"
  (setup
    (app "tests/desktop/m3/forms.roc")
    (hosts desktop))
  (steps
    (click (css "#first-label"))
    (expect-focused (css "#first"))
    (only desktop (host type "#first" "x"))
    (click (css "#go"))
    (expect-focused (css "#go"))
    (expect-text (css "#log") "focus true|down|change x|blur x|focus false|click")
    (click (css "#first"))
    (press "Tab")
    (expect-focused (css "#go"))
    (click (css "#greet"))
    (only desktop (host expect nofocus))
    (click (css "#first"))
    (only desktop (host type "#first" "y"))
    (click (css "#greet"))
    (only desktop (host expect nofocus))
    (expect-text (css "#log") "focus true|down|change x|blur x|focus false|click|focus true|blur x|focus false|focus true|change xy|blur xy|focus false")
    (expect-law)))
