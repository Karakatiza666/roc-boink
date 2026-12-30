; A `<link>`: an `href` from `/` pushes the route; with no `href` it only sends `click`.
(test "Controls: link"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-visible (role link :name "Settings"))
    (click (role link :name "Show more"))
    (expect-visible (text "Shown more 1 times"))
    (click (role link :name "Settings"))
    (expect-current-location "/settings")
    (expect-visible (text "Shown more 1 times"))
    (expect-law)))
