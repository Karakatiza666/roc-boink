; A `<disclosure>` with `bind:open`: a click on its title opens and closes it, and its content
; is out of sight while it is closed. A `<group-box>` is a group named by its title.
(test "Controls: disclosure"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-visible (role group :name "Network"))
    (expect-visible (text "Proxy is off"))
    (expect-absent (text "Advanced content"))
    (click (label "Advanced"))
    (expect-visible (text "Advanced content"))
    (expect-visible (text "Advanced is open"))
    (click (label "Advanced"))
    (expect-absent (text "Advanced content"))
    (expect-absent (text "Advanced is open"))
    (expect-law)))
