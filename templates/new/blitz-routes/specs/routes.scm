; specs/routes.scm: the routes of `boink new --routes`. `boink test` runs it on the Blitz spec
; driver, with no window. The app is the app directory's, so the spec names no app. The spec
; navigates to the page.
(test "routes: home, then about"
  (setup)
  (steps
    (expect-visible (text "The page of the URL /: routes/Page.boink."))
    (navigate "/about")
    (expect-visible (text "The page of the URL /about: routes/about/Page.boink."))))
