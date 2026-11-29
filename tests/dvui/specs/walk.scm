; The steps of the DVUI walk (docs/BOINK_SPECS.md 6.4, SP3c) on tests/dvui/apps/spec_walk.roc:
; every action goes through DVUI's widgets on its testing backend. A focus with no click,
; keys by their spec names (a letter types its text, an upper-case one with Shift), Enter
; in the entry, Tab to the next widget, a key no widget takes, the pointer over a widget,
; a widget's box, the color scheme, and a walk verb as a host line (the slider's drag).
; The engine driver refuses it (focus; walk.dvui.verdict); its app is of the dvui
; vocabulary only (walk.desktop.verdict).
(test "Walk: focus, keys, pointer and the theme through DVUI's widgets"
  (setup (app "tests/dvui/apps/spec_walk.roc" dvui))
  (steps
    (expect-visible (role button :name "Hover"))
    (focus (label "Name"))
    (expect-focused (label "Name"))
    (expect-text (css "#log") "focus in")
    (press "a")
    (press "B")
    (expect-text (css "#echo") "name aB")
    (press (label "Name") "Enter")
    (expect-text (css "#sent") "sent aB")
    (press "Tab")
    (expect-focused (role button :name "Hover"))
    (expect-text (css "#log") "hb focus")
    (press "x")
    (expect-text (css "#log") "key x")
    (pointer-move (role button :name "Hover"))
    (expect-text (css "#hovered") "hovered yes")
    (pointer-move (css "#log"))
    (expect-text (css "#hovered") "hovered no")
    (expect-text (css "#scheme") "scheme light")
    (only dvui-walk
      (scheme dark)
      (host slide "#level" 42))
    (expect-text (css "#scheme") "scheme dark")
    (expect-attr (css "#level") "value" "42")
    (expect-law)))
