; specs/routes.scm: the routes of `boink new --routes --platform=dvui`. `boink test` runs it on
; the native host, with no window. The app is the app directory's, so the spec names no app.
(test "routes: home, then about by its button"
  (setup)
  (steps
    (expect-visible (text "The page of the URL /: routes/Page.boink."))
    (click (role button :name "About"))
    (expect-visible (text "The page of the URL /about: routes/about/Page.boink."))))
