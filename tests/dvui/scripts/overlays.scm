; Converted from tests/dvui/scripts/overlays.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Batch 2A overlays and panes (tests/dvui/apps/overlays.roc)
; through DVUI's testing backend. Regenerate the rect goldens after an intended change with
; BOINK_GOLDEN_WRITE=1, then review the diff.
(test "DVUI scripts/overlays"
  (setup
    (app "tests/dvui/apps/overlays.roc" dvui)
    (hosts dvui-walk))
  (steps
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/overlays-start.rects")
      ; The menu bar: File opens a floating menu; an item runs and closes the chain.
      (host press menu @0)
      (host expect shown "#open" "true")
      (host expect rects "tests/dvui/goldens/overlays-menu.rects"))
    (click (css "#open"))
    (expect-text (css "#log") "open")
    (only dvui-walk
      (host expect shown "#open" "false")
      ; A submenu (File > Recent > a.txt).
      (host press menu @0)
      (host press menu @1))
    (click (css "#recent1"))
    (expect-text (css "#log") "recent")
    (only dvui-walk (host expect shown "#recent1" "false"))
    ; An item directly in the bar.
    (click (css "#help"))
    (expect-text (css "#log") "help")
    ; The dialog: a button inside, Escape, a click on the gray area.
    (click (css "#ask"))
    (expect-count (css "dialog") 1)
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/overlays-dialog.rects")
      ; The window under the dialog takes no input.
      (host click_at "#ask" 4 4))
    (expect-text (css "#log") "dismissed")
    (expect-count (css "dialog") 0)
    (click (css "#ask"))
    (click (css "#yes"))
    (expect-text (css "#log") "yes")
    (expect-count (css "dialog") 0)
    (click (css "#ask"))
    (press "Escape")
    (expect-text (css "#log") "dismissed")
    (expect-count (css "dialog") 0)
    ; The model-owned popover: opens below its anchor; Escape and a click outside dismiss it.
    (click (css "#toggle"))
    (only dvui-walk
      (host expect shown "#popbody" "true")
      (host expect rects "tests/dvui/goldens/overlays-popover.rects"))
    (click (css "#inpop"))
    (expect-text (css "#log") "inpop")
    (press "Escape")
    (only dvui-walk (host expect shown "#popbody" "false"))
    (click (css "#toggle"))
    (only dvui-walk
      (host expect shown "#popbody" "true")
      (host press "#log")
      (host expect shown "#popbody" "false"))
    ; The hover popover (host state): opens while the pointer rests on the anchor.
    (pointer-move (css "#hovanchor"))
    (only dvui-walk (host expect shown "#hovbody" "true"))
    (expect-text (css "#log") "hover open")
    (pointer-move (css "#tabs"))
    (only dvui-walk (host expect shown "#hovbody" "false"))
    (expect-text (css "#log") "hover closed")
    ; The context menu: a right click opens it.
    (only dvui-walk
      (host expect shown "#ctxcopy" "false")
      (host context "#ctxtarget")
      (host expect shown "#ctxcopy" "true"))
    (click (css "#ctxcopy"))
    (expect-text (css "#log") "copy")
    (only dvui-walk (host expect shown "#ctxcopy" "false"))
    ; Tabs: the content is the selected tab's (a `switch`).
    (expect-count (css "#ta") 1)
    (expect-count (css "#tb") 0)
    (only dvui-walk (host pick "#tabs" b))
    (expect-attr (css "#tabs") "selected" "b")
    (expect-count (css "#ta") 0)
    (expect-text (css "#tb") "B content")
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/overlays-tabs.rects")
      ; The split pane: the handle dragged from the middle to a quarter.
      (host drag "#split" 200 20 100 20))
    (expect-attr (css "#split") "value" "0.2449")
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/overlays-split.rects")
      ; Expanders: model-owned and host-owned.
      (host expect shown "#morebody" "false")
      (host press "#more")
      (host expect shown "#morebody" "true"))
    (expect-law)
    (only dvui-walk
      (host press "#more")
      (host expect shown "#morebody" "false")
      (host press "#host")
      (host expect shown "#hostbody" "true"))
    (expect-law)))
