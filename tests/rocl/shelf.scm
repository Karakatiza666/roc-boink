; tests/rocl/shelf on DVUI: the boxes of Shelf.rocl are in the window, in the order of the file, each
; with its line, its depth and its name.
(test "Shelf.rocl on DVUI: the window has the boxes of the file"
  (setup
    (app "tests/rocl/shelf/app.roc")
    (app "tests/rocl/shelf/dvui.roc" dvui)
    (hosts dvui))
  (steps
    (expect-text (css "#shelf") "14:0 =4, 15:0 front=3, 10:1 lid=1, 17:0 post#0=5, 18:1 =2, 17:0 post#1=6, 18:1 =2")))
