; A deep link of the routed example on the web (the page's URL, which the dev server answers with
; the app's page; its flags are the URL and the history index): the post's page with its data and
; title at once, under its layouts. A link to the guarded page while signed out replaces it with
; the login, which never shows the new post; Back returns to the post. The Blitz host's deep link is
; routes_deep_link_blitz.scm.
(test "routes: a deep link, then a guarded link"
  (setup
    (page "/routes_tpl/posts/3")
    (hosts web))
  (steps
    (expect-text (css "#post-title") "Post 3")
    (expect-document-title "Post 3")
    (expect-current-location "/routes_tpl/posts/3")
    (expect-visible (css "#posts-layout"))
    (click (css "#to-new"))
    (expect-current-location "/routes_tpl/login")
    (expect-absent (css "#new-post"))
    (back)
    (expect-current-location "/routes_tpl/posts/3")
    (expect-text (css "#post-title") "Post 3")
    (expect-law)))
