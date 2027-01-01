; The keys of menu items: a key runs the enabled item of the menu bar that has it, a disabled
; item's key does nothing, and a `<shortcut>` with the same key hears it first (Mod+K): its
; menu item runs only when it is chosen. A host that gives no key to the menu bar fails here
; (the mutant menu-keys of scripts/spec-macos.sh).
(test "Menus: the keys of menu items, and a shortcut that wins"
  (setup
    (app "examples/macos/menus/app.roc" macos))
  (steps
    (press "Primary+n")
    (expect-visible (text "3 notes, by Date"))
    (press "Primary+Shift+Backspace")
    (expect-visible (text "0 notes, by Date"))
    (press "Primary+p")
    (expect-visible (text "0 notes, by Date"))
    (press "Primary+n")
    (press "Primary+p")
    (expect-visible (text "1 notes, by Date, pinned"))
    (press "Primary+k")
    (expect-visible (text "Log: shortcut"))
    (only macos (menu "Note" "Clear Log"))
    (expect-visible (text "Log: menu"))
    ; `<boink:key>`: the handler gets the canonical form of the shortcut that matched.
    (press "Primary+j")
    (expect-visible (text "Log: mod+j"))
    (press "Primary+Shift+l")
    (expect-visible (text "Log: mod+shift+l"))
    (expect-law)))
