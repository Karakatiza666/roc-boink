; MS-SI1: the status item controls the watch from the menu bar and shows its time, and the Dock
; icon shows the laps and the seconds of the running minute. With the window closed, the app
; keeps running, and the status item shows the window again.
(test "Stopwatch: status item and Dock tile"
  (setup
    (app "examples/macos/stopwatch/app.roc" macos))
  (steps
    (expect-attr (css "status-item") "title" "0:00")
    (expect-attr (css "dock-tile") "badge" "")
    (expect-attr (css "dock-tile") "progress" "idle")
    (only macos (status-item "watch" "Start"))
    (advance 1250)
    (expect-attr (css "status-item") "title" "0:01")
    (expect-attr (css "dock-tile") "progress" "determinate 1 60")
    (click (role button :name "Lap"))
    (expect-attr (css "dock-tile") "badge" "1")
    (close-window)
    (expect-attr (role window :name "Stopwatch") "visible" "false")
    (only macos (expect-running))
    (only macos (status-item "watch" "Show Window"))
    (expect-attr (role window :name "Stopwatch") "visible" "true")
    (only macos (status-item "watch" "Stop"))
    (expect-attr (css "dock-tile") "progress" "idle")
    (expect-text (css "text" :nth 0) "0:01.25")
    (expect-law)))
