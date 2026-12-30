; `Dvui.code_editor` in an app without `editor: {}` (tests/dvui/apps/editor_unlinked.roc): the
; first drawing tells the line to add.
(test "DVUI scripts/editor_unlinked"
  (setup
    (app "tests/dvui/apps/editor_unlinked.roc" dvui)
    (hosts dvui-walk))
  (steps
    (only dvui-walk (host checks "<code_editor>: add `editor: {}` to `main = App.{ ... }`"))
    (click (css "#open"))
    (expect-count (css "#src") 1)))
