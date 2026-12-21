; JF1 (behavior text, rules SSR1 to SSR4): the server render writes a textarea's value as its text
; (HTML 4.10.11: a textarea's default value is its child text content; the parser drops one line
; break right after the start tag, 13.2.6.4.7, and turns a CR into one, 13.2.3.5, so a value that
; starts with either needs one more; `<` and `&` escaped, so `</textarea>` in the value does not
; end the element), and a select's value as the `selected` attribute of its option (4.10.10: an
; option's selectedness starts from `selected`; its value is its `value` attribute, else its text
; stripped and collapsed; options in an `optgroup` count). The page's script puts what the browser
; parsed from the server's HTML, before the runtime starts, in the title. A select whose model
; value no option has shows its first option until the runtime starts (the parser's default, a
; limit), and no option after it (L1). Hydration adopts the textareas with their server text
; (SSR4). Web only: a served page.
(test "the server render writes a textarea's text and a select's selected option"
  (setup
    (page "/hydrate_fields_l3/")
    (hosts web))
  (steps
    (expect-document-title "note=\"hello world\" lead=\"\\nlead\" markup=\"<b>&</textarea>\" cr=\"\\ncr\" empty=\"\" fruit=\"kiwi\" none=\"apple\" pie=\"kiwi pie\"")
    (expect-hydrated)
    (expect-value (css "#note") "hello world")
    (expect-value (css "#fruit") "kiwi")
    (expect-value (css "#none") "")
    (expect-value (css "#pie") "kiwi pie")
    (expect-law)
    (fill (css "#note") "typed")
    (expect-text (css "#model") "typed|kiwi")
    (expect-law)))
