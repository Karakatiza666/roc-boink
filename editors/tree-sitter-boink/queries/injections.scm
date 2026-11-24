; The script blocks are Roc.
((raw_text) @injection.content
  (#set! injection.language "roc"))

; A hole, a block's condition or source, a handler's statements: Roc.
((expression) @injection.content
  (#set! injection.language "roc")
  (#set! injection.include-children))
