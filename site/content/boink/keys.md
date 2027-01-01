---
description: "The key syntax of shortcuts: the modifiers, the key names and the errors of a keys attribute."
---

A shortcut is written as text, such as `mod+shift+k`. It is the same on the web, on Blitz, on DVUI and on macOS, where `<boink:key event="shortcut" keys="...">` takes it ([web](/docs/web/events), [DVUI](/docs/dvui/keys), [macOS](/docs/macos/events)). On macOS `<menu-item keys="...">` also takes one shortcut ([menus](/docs/macos/menus)). boink checks the text when it compiles the app.

## The form of a shortcut

A shortcut is modifiers, each one time and in any order, then one key, with `+` between. Case is free: `Mod+Shift+K` is `mod+shift+k`.

## Modifiers

| Name | Key |
|---|---|
| `mod` | Command on Apple, Control on other systems |
| `ctrl` | Control |
| `cmd` (or `meta`) | Command on Apple, the Windows or Super key on other systems |
| `alt` | Alt, which is Option on Apple |
| `shift` | Shift |

`mod` with `ctrl` or `cmd` is an error: on one family of systems they are the same key.

## Keys

| Keys | Names |
|---|---|
| Letters and digits | `a` to `z`, `0` to `9` (also `zero` to `nine`) |
| Function keys | `f1` to `f12` |
| Editing | `enter`, `escape`, `space`, `tab`, `backspace`, `delete`, `insert` |
| Movement | `home`, `end`, `page_up`, `page_down`, `up`, `down`, `left`, `right` |
| Punctuation | `minus`, `equal`, `comma`, `period`, `slash`, `semicolon`, `quote`, `backquote`, `backslash`, `bracket_left`, `bracket_right` |

The names of the browser also work: `pageup`, `pagedown`, `arrowup`, `arrowdown`, `arrowleft`, `arrowright`, `bracketleft`, `bracketright`.

A punctuation key has a name, not its character: write `mod+slash`, not `mod+/`. `+` is the separator, so it is never a key.

A target can have fewer keys than this list. Then the error names the keys that it has.
