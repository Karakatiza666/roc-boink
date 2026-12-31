; Highlighting of .boink templates. The Roc in holes and script blocks is
; highlighted by the Roc grammar (injections.scm).

(comment) @comment

; Tags
(tag_name) @tag
(component_name) @type
["<" ">" "</" "/>"] @punctuation.bracket
(script_open) @tag
(script_close) @tag

; The `import` lines at the top of a script
(import "import" @keyword)
(import ["as" "exposing"] @keyword)
(import_path) @string.special.path
(import_file) @string
(import (identifier) @type)
(roc_comment) @comment

; Attributes and directives: `bind:value`, `class:done`, `style:color`
(attribute name: (attribute_name) @keyword
  argument: (attribute_argument) @attribute)
; A handler, `onclick`, `on` of a subscription, and its mode, `|shape`
((attribute name: (attribute_name) @function !argument)
  (#match? @function "^on"))
((attribute name: (attribute_name) @attribute !argument)
  (#not-match? @attribute "^on"))
(attribute (modifier) @keyword.modifier)
(attribute ["|" ":"] @punctuation.delimiter)
(attribute "=" @operator)
(quoted_value ["\"" "'"] @string)
(unquoted_value) @string
(attribute_text) @string

; Text
(entity) @string.special

; Holes and block tags: the braces and sigils are template syntax
(hole ["{" "}"] @punctuation.special)
["{#" "{:" "{/" "{@"] @punctuation.special
(if_start "}" @punctuation.special)
(else_tag "}" @punctuation.special)
(each_start "}" @punctuation.special)
(key_start "}" @punctuation.special)
(await_start "}" @punctuation.special)
(then_tag "}" @punctuation.special)
(catch_tag "}" @punctuation.special)
(snippet_start "}" @punctuation.special)
(match_start "}" @punctuation.special)
(case_tag "}" @punctuation.special)
(render_start "}" @punctuation.special)
(block_end "}" @punctuation.special)
(const_tag "}" @punctuation.special)
(render_tag "}" @punctuation.special)
(html_tag "}" @punctuation.special)
(load_tag "}" @punctuation.special)

["if" "else" "each" "as" "key" "delay" "await" "then" "catch" "snippet" "match" "case" "select" "lazy" "onrange" "const" "render" "at" "html" "load"] @keyword
(block_name) @keyword

; Names a template binds
(each_start item: (identifier) @variable.parameter)
(each_start index: (identifier) @variable.parameter)
(key_start name: (identifier) @variable.parameter)
(await_start value: (identifier) @variable.parameter)
(then_tag value: (identifier) @variable.parameter)
(catch_tag error: (identifier) @variable.parameter)
(const_tag name: (identifier) @variable)
(snippet_start name: (identifier) @function)
(snippet_parameter parameter: (identifier) @variable.parameter)
