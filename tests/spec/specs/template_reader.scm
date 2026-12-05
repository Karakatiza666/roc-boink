; The template reader of runtime.js (row TR1): tests/spec/template_reader, and markup through
; `build` and the ref walk by the web host line `template` (platforms/web/www/test-template.js:
; MARKUP, the ref paths, and the dump of the clone or `error: ...`).
; - A ref into a `template` steps into its `.content`, where the reader puts its children.
; - A ref path past the nodes is an error that names the template, the ref and its path.
; - A `<` with no tag name is an error. The end of the input ends a value, a comment, a tag or
;   an end tag; an end tag with no open element is nothing.
; - The engine's forms (void and raw text by the lowercased tag, in HTML only) read as before.
; The host lines change the page with no static render, so the law steps come first.
(test "template reader: refs into a template, markup that the engine does not print"
  (setup
    (app "tests/spec/template_reader/app.roc")
    (hosts web))
  (steps
    (expect-law)
    (expect-text (css "#after") "0")
    (click (css "#inc"))
    (expect-text (css "#after") "1")
    (expect-law)
    (only web
      (host template "<p></p>" "0.3" "error: boink: template 1048576: ref 0 (path 0.3) names no node: the template's HTML makes 1 top nodes")
      (host template "<template><p><!----></p></template>" "0.0.0" "<template>[<p>\"@0\"</p>]</template>")
      (host template "<p>a</p><" "" "error: boink: template markup: no tag name at byte 8")
      (host template "<p><></p>" "" "error: boink: template markup: no tag name at byte 3")
      (host template "<p a=\"xy" "" "<p a=\"xy\"></p>")
      (host template "<p></p><!--ab" "" "<p></p><!--ab-->")
      (host template "<p a" "" "<p a=\"\"></p>")
      (host template "<p>x</p" "" "<p>\"x\"</p>")
      (host template "<style>a</style" "" "<style>\"a\"</style>")
      (host template "</p>x" "" "\"x\"")
      (host template "<BR>x" "" "<br></br>\"x\"")
      (host template "<IMG a=\"1\">" "" "<img a=\"1\"></img>")
      (host template "<STYLE>a<b</STYLE>" "" "<style>\"a<b\"</style>")
      (host template "<svg><style>a&lt;b</style></svg>" "" "<svg:svg><svg:style>\"a<b\"</svg:style></svg:svg>")
      (host template "<svg><script>a&lt;b</script></svg>" "" "<svg:svg><svg:script>\"a<b\"</svg:script></svg:svg>"))))
