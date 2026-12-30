; specs/counter.scm: the counter of `boink new`. `boink test` runs it on the DVUI spec driver,
; with no window. The app is the app directory's, so the spec names no app. The DVUI driver
; finds widgets by `css` (tag and id) and reads them with `expect-text`.
(test "counter goes up and down"
  (setup)
  (steps
    (expect-text (css "label") "0")
    (click (css "button#inc"))
    (click (css "button#inc"))
    (expect-text (css "label") "2")
    (click (css "button#dec"))
    (expect-text (css "label") "1")))
