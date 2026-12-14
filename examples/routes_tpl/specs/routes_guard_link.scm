; A deep link to the guarded page while signed out (the web): the guard's effect replaces the URL
; with the login's at the mount, before the router's add-on has loaded (runtime.js keeps the
; command until it has), and the new post never shows.
(test "routes: a deep link to a guarded page"
  (setup
    (page "/routes_tpl/posts/new")
    (hosts web))
  (steps
    (expect-current-location "/routes_tpl/login")
    (expect-document-title "Log in")
    (expect-absent (css "#new-post"))
    (expect-law)))
