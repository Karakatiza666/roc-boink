; Converted from tests/desktop/m3/placeholder.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: placeholders on a real Blitz document
; (forms.roc), patch 0004: an empty text input or textarea paints its `placeholder` in its
; text colour at 54% opacity; text (or an IME preedit) hides it. Pixel goldens of the top of
; the window (vello_cpu, the bundled font), and the rect golden of the whole document.
(test "Desktop m3/placeholder"
  (setup
    (app "tests/desktop/m3/forms.roc")
    (hosts desktop))
  (steps
    (size 480 400)
    (only desktop
      (host expect rects "tests/desktop/m3/goldens/forms.rects")
      (host expect pixels "tests/desktop/m3/goldens/placeholder-empty.png")
      ; The placeholders are painted: pixels in each empty field that are not its background
      ; (measured 250, 495 and 168; without patch 0004 there are none, and the golden's
      ; tolerance, 960 pixels, would not see that). Half the measured counts, so that a caret
      ; (about 20 pixels) does not pass for a placeholder.
      (host expect ink "#name" 120)
      (host expect ink "#email" 240)
      (host expect ink "#notes" 80)
      (host type "#name" "ada")
      (host type "#email" "a")
      (host expect pixels "tests/desktop/m3/goldens/placeholder-typed.png"))
    (press "Backspace")
    (expect-value (css "#email") "")
    (only desktop
      (host expect ink "#email" 240)
      (host focus "#notes")
      (ime enable)
      (ime preedit "あ" 3)
      (host expect pixels "tests/desktop/m3/goldens/placeholder-preedit.png")
      (ime preedit "" 0)
      (ime commit "")
      (ime disable))
    (expect-law)))
