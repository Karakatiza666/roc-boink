; Component children (JF7, docs/TEMPLATES_DESIGN.md) on the web, Blitz, DVUI and macOS
; runners, one golden: content in each slot of a use and the fallbacks of a use with none;
; content in a component parent (its handler writes the parent's state) with a forward; a
; slot argument in an each. A handler in content writes the app's field, and a component
; that closes its `{#if}` takes the content in it away. Twins: tests/spec/slots_tpl (web and
; Blitz), tests/boink/target_dvui_slots (DVUI), tests/boink/target_macos_slots (macOS).
; The hole calls of each click (K2) are checked on macOS only, golden slots.macos.verdict. The
; web twin is the same template in the op list form and gives the same counts (a run of the
; web runner with these steps, 2026-12-06). The DVUI twin is the view form, with other counts
; for `name` and `m` (its script tests/boink/target_dvui_slots/slots.txt holds them).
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
    (only macos (expect-calls 6))
    (expect-count (text "k:1") 1)
    (expect-count (text "p1") 1)
    (click (role button :name "name"))
    (only macos (expect-calls 5))
    (expect-count (text "h:N!") 1)
    (expect-count (text "x:N!") 1)
    (expect-count (text "z:N!") 1)
    (expect-count (text "N!") 1)
    (click (role button :name "m"))
    (only macos (expect-calls 4))
    (expect-count (text "m:1") 1)
    (click (role button :name "toggle" :nth 0))
    (only macos (expect-calls 2))
    (expect-count (text "k:1") 0)
    (expect-count (text "h:N!") 1)
    (click (role button :name "toggle" :nth 0))
    (only macos (expect-calls 3))
    (expect-count (text "k:1") 1)
    (click (role button :name "toggle" :nth 1))
    (only macos (expect-calls 3))
    (expect-count (text "none") 0)
    (click (role button :name "toggle" :nth 2))
    (only macos (expect-calls 3))
    (expect-count (text "m:1") 0)
    (expect-count (text "z:N!") 0)
    (click (role button :name "toggle" :nth 2))
    (only macos (expect-calls 5))
    (expect-count (text "m:1") 1)
    (expect-count (text "z:N!") 1)
    (click (role button :name "up" :nth 1))
    (only macos (expect-calls 6))
    (expect-count (text "r11") 1)
    (click (role button :name "ren"))
    (only macos (expect-calls 9))
    (expect-count (text "one'") 1)
    (expect-law)))
