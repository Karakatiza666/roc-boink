; The routed SSR example (rt-router.md 9; scripts/e2e-deploy.sh runs it on each flavor). The server
; takes the status from `Route.parse` in one `match` (404 for the catch-all page, 308 for a
; trailing slash, 200 otherwise), answers a guard's verdict with a 302 and `Location: Route.href`,
; and puts `Html.title_of` into the shell's `<title>`. The raw responses are checked first
; (no redirect is followed); then the page hydrates, and the router (router.js) takes the links.
(test "ssr routes: statuses, redirects, titles, and the router after hydration"
  (setup
    (page "/items/3?name=Ada")
    (hosts web))
  (steps
    (expect-status "/" 200)
    (expect-status "/items/3?name=Ada" 200)
    (expect-status "/greet?name=Bo" 200)
    (expect-status "/nope" 404)
    (expect-status "/items/x" 404)
    (expect-status "/a/b/c" 404)
    (expect-status "/items/3/" 308)
    (expect-header "/items/3/?name=Ada" location "/items/3?name=Ada")
    (expect-header "/items/3//" location "/items/3")
    (expect-status "/account" 302)
    (expect-header "/account" location "/login")
    (expect-body-lacks "/account" "id=\"account\"")
    (expect-status "/login" 200)
    ; The title of the shell is the page's: the last `<boink:title>` the render shows.
    (expect-body-has "/" "<title>Boink SSR</title>")
    (expect-body-has "/items/3" "<title>Items 3</title>")
    (expect-body-has "/nope" "<title>Not found</title>")
    (expect-body-has "/login" "<title>Log in</title>")
    ; The page as the browser has it: adopted, the title and the location kept.
    (expect-adopted)
    (expect-document-title "Items 3")
    (expect-current-location "/items/3?name=Ada")
    (expect-count (css "#items li") 3)
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    ; A link is a push: the layout's state stays, the page and the title change.
    (click (css "#to-home"))
    (expect-current-location "/")
    (expect-document-title "Boink SSR")
    (expect-count (css "#items li") 0)
    (expect-text (css "#count") "1")
    ; The guard in the browser: logged out, the account link ends at the login page.
    (click (css "#to-account"))
    (expect-current-location "/login")
    (expect-document-title "Log in")
    (expect-count (css "#account") 0)
    (click (css "#login"))
    (click (css "#to-account"))
    (expect-current-location "/account")
    (expect-document-title "Account of ann")
    (expect-text (css "#account") "Signed in as ann")))
