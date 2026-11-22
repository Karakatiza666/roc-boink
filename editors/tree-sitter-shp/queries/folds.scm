; Tags and blocks are flat (grammar.js), so only nodes that span lines on
; their own fold: a script block, a long start tag, a comment.
(script_element) @fold
(start_tag) @fold
(self_closing_tag) @fold
(comment) @fold
