; specs/routes.scm: the routes of `boink new --routes --platform=dvui`. `boink test` runs it on
; the DVUI spec driver, with no window. The app is the app directory's, so the spec names no app.
(test "routes: home, then about by its button"
  (setup)
  (steps
    (expect-text (css "label#page") "The page of the URL /: routes/Page.boink.")
    (click (css "button#about"))
    (expect-text (css "label#page") "The page of the URL /about: routes/about/Page.boink.")))
