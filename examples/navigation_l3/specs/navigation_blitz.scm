; The navigation app (examples/navigation_l3/app.roc) on the Blitz host (RT5): the host keeps the
; history of the router's port `boink.nav` (platforms/blitz/host/src/nav.rs). `(initial-location)` is
; the app's `--route=` and what `current_url!` answers; `Router.replace!` and `Router.push!` are
; entries and events; a click on a link inside the app is a push; Back, Forward, Alt+Left and Alt+Right
; move along the entries; a link to another site opens the system browser (the spec host records the
; opener and starts nothing), and so does `Router.load!` of a URL of the app, which has no page to
; load (one log line). The web and native runs of the same app are navigation.scm.
(test "navigation: the Blitz host's history, links and Back"
  (setup
    (app "examples/navigation_l3/app.roc")
    (initial-location "/navigation_l3/")
    (hosts blitz))
  (steps
    (expect-current-location "/navigation_l3/")
    (fill (css "#search") "first")
    (fill (css "#search") "hats on")
    (expect-current-location "/navigation_l3/?q=hats+on")
    (click (css "#push"))
    (expect-current-location "/navigation_l3/?demo=push")
    (expect-text (css "#query") "Current query:")
    ; A link inside the app is a push.
    (click (css "#about"))
    (expect-current-location "/navigation_l3/about")
    (back)
    (expect-current-location "/navigation_l3/?demo=push")
    (back)
    (expect-current-location "/navigation_l3/?q=hats+on")
    (expect-text (css "#query") "Current query: hats on")
    (forward)
    (expect-current-location "/navigation_l3/?demo=push")
    ; Alt+Left and Alt+Right go back and forward. The Roc side followed: a query written on the way.
    (press "Alt+ArrowLeft")
    (expect-text (css "#query") "Current query: hats on")
    (press "Alt+ArrowRight")
    (expect-text (css "#query") "Current query:")
    ; Forward again, to the link's entry; the pushes and Back opened no browser.
    (forward)
    (expect-current-location "/navigation_l3/about")
    (only blitz (host expect opened))
    ; Another site opens the browser and keeps the page.
    (click (css "#docs"))
    (only blitz (host expect opened "xdg-open" "https://example.com/docs"))
    (expect-current-location "/navigation_l3/about")
    (click (css "#reload"))
    (only blitz (host expect log "not loaded: /navigation_l3/about?reloaded=1 (a desktop app has no page to load; use Router.push!)"))
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
