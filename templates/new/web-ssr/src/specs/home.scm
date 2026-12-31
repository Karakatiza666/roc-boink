; specs/home.scm: the routes of `boink new --ssr`. `boink test` runs it on the native host,
; with no browser and no server. The app is the app directory's, so the spec names no app. A
; link click does not move the native runner: the spec navigates to the page instead.
(test "routes: home, then about"
  (setup)
  (steps
    (expect-visible (text "The page of the URL /: routes/Page.boink."))
    (navigate "/about")
    (expect-visible (text "The page of the URL /about: routes/about/Page.boink."))))
