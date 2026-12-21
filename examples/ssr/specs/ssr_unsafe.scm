; H4 (RV5, PV8): a view from data with a `javascript:` URL, handler attributes (`onclick`, `ONERROR`), a
; `script` tag, a tag name with a space and `onerror=x`, and the text `<script>`: from the server's
; page and from a client navigation (mounted from data) nothing runs (a script or a handler would
; set the document title to `ran`), the attributes are left out, the bad name is `boink-refused`,
; and the text stays text. The Roc side is the expects of app.roc (Html.render). The
; `script` tag of data is left out of the page and of the client's mount (View.stateless).
(test "ssr unsafe: data that tries to run does not run"
  (setup
    (page "/unsafe")
    (hosts web))
  (steps
    (expect-status "/unsafe" 200)
    (expect-body-has "/unsafe" "<boink-refused id=\"u-name\">name</boink-refused>")
    (expect-body-has "/unsafe" "<p id=\"u-text\">&lt;script&gt;document.title = 'ran'&lt;/script&gt;</p>")
    (expect-body-lacks "/unsafe" "u-script")
    (expect-body-lacks "/unsafe" "javascript:")
    (expect-body-lacks "/unsafe" "onclick")
    (expect-body-lacks "/unsafe" "ONERROR")
    (expect-adopted)
    (expect-document-title "Unsafe")
    (expect-count (css "boink-refused") 1)
    (expect-count (css "#unsafe script, #u-script") 0)
    (expect-count (css "#unsafe [onclick], #unsafe [onerror], #unsafe [href], #unsafe [ONERROR]") 0)
    (expect-text (css "#u-text") "<script>document.title = 'ran'</script>")
    (click (css "#u-click"))
    (click (css "#u-link"))
    (click (css "#u-handler"))
    (expect-document-title "Unsafe")
    ; The same data mounted in the browser: a client navigation away and back.
    (click (css "#to-values-2"))
    (expect-current-location "/values")
    (click (css "#to-unsafe"))
    (expect-current-location "/unsafe")
    (expect-document-title "Unsafe")
    (expect-count (css "boink-refused") 1)
    (expect-count (css "#unsafe script, #u-script") 0)
    (expect-count (css "#unsafe [onclick], #unsafe [onerror], #unsafe [href], #unsafe [ONERROR]") 0)
    (expect-text (css "#u-text") "<script>document.title = 'ran'</script>")
    (click (css "#u-click"))
    (click (css "#u-link"))
    (click (css "#u-handler"))
    (expect-document-title "Unsafe")))
