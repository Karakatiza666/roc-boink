---
description: "The standard menu bar of a macOS app: the App, File, Edit, View, Go, Window and Help menus and their keys."
---

A macOS app has the standard menu bar. You do not declare it, and it needs no code in the app. AppKit enables each item when something can do its action.

| Menu | Items and keys |
|---|---|
| App (the name of the app) | About, Services, Hide (Command-H), Hide Others (Option-Command-H), Show All, Quit (Command-Q) |
| File | Close Window (Command-W) |
| Edit | Undo (Command-Z), Redo (Shift-Command-Z), Cut (Command-X), Copy (Command-C), Paste (Command-V), Delete, Select All (Command-A) |
| View | Enter Full Screen (Control-Command-F) |
| Go | Back (Command-[), Forward (Command-]), for the [history of the app](/docs/boink/routing) |
| Window | Minimize (Command-M), Zoom, Bring All to Front, and the list of windows |
| Help | The search field of macOS |

- The Edit menu acts on the text field or text area that has the focus.
- Close Window closes the window. The app then ends, because it has one window.
- A [`<shortcut>`](/docs/macos/events) takes its key before the menu. So a shortcut for Command-W runs, and the window stays open.
- The titles of these items are in English.
