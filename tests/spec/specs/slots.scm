; Component children (JF7, docs/TEMPLATES_DESIGN.md) on the web, Blitz, DVUI and macOS
; runners, one golden: content in each slot of a use and the fallbacks of a use with none;
; content in a component parent (its handler writes the parent's state) with a forward; a
; slot argument in an each. A handler in content writes the app's field, and a component
; that closes its `{#if}` takes the content in it away. Twins: tests/spec/slots_tpl (web and
; Blitz), tests/boink/target_dvui_slots (DVUI), tests/boink/target_macos_slots (macOS).
(test "slots: content, fallbacks, a forward and a slot argument"
  (setup
    (app "tests/spec/slots_tpl/app.roc")
    (app "tests/boink/target_dvui_slots/app.roc" dvui)
    (app "tests/boink/target_macos_slots/app.roc" macos)
    (hosts web blitz dvui macos))
  (steps
    (expect-count (text "h:N") 1)
    (expect-count (text "B") 1)
    (expect-count (text "N") 1)
    (expect-count (text "none") 1)
    (expect-count (text "x:N") 1)
    (expect-count (text "last") 3)
    (click (role button :name "k"))
    (expect-count (text "k:1") 1)
    (expect-count (text "p1") 1)
    (click (role button :name "name"))
    (expect-count (text "h:N!") 1)
    (expect-count (text "x:N!") 1)
    (expect-count (text "z:N!") 1)
    (expect-count (text "N!") 1)
    (click (role button :name "m"))
    (expect-count (text "m:1") 1)
    (click (role button :name "toggle" :nth 0))
    (expect-count (text "k:1") 0)
    (expect-count (text "h:N!") 1)
    (click (role button :name "toggle" :nth 0))
    (expect-count (text "k:1") 1)
    (click (role button :name "toggle" :nth 1))
    (expect-count (text "none") 0)
    (click (role button :name "toggle" :nth 2))
    (expect-count (text "m:1") 0)
    (expect-count (text "z:N!") 0)
    (click (role button :name "toggle" :nth 2))
    (expect-count (text "m:1") 1)
    (expect-count (text "z:N!") 1)
    (click (role button :name "up" :nth 1))
    (expect-count (text "r11") 1)
    (click (role button :name "ren"))
    (expect-count (text "one'") 1)
    (expect-law)))
