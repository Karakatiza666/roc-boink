## Markdown as a plain tree. `Md.parse` reads CommonMark 0.31.2 with GFM pipe tables and gives
## the blocks of a text: recursive values with plain text (no byte offsets), made to be shown
## or searched. The types have `==` and JSON encoders and parsers (`Encoding.Json`), so a
## tree can go from a server to a browser.
##
## `parse` never fails. The package has no size limit: the caller caps its input. The time is
## linear in the size of the text. `max_depth` limits the nesting of the tree.
##
## `Block`, `Inline`, `Src`, `Slug`, `Pos` and `Hole`, also exposed, are for the build plugin
## (plugins/markdown), not stable. Use `Md` only.
import Tree
import Slug

Md :: [].{

	## What `parse` reads. `tables`: GFM pipe tables. `autolinks`: GFM bare URLs and emails
	## become links. `ids`: headings get ids. `max_depth`: the most nesting of containers
	## (quotes, lists) and of emphasis and links; deeper content joins the container at
	## `max_depth`, so a reader never recurses deeper.
	Opts : { tables : Bool, autolinks : Bool, ids : Bool, max_depth : U64 }

	## tables on, autolinks on, ids on, max_depth 32.
	default : Md.Opts
	default = { tables: Bool.True, autolinks: Bool.True, ids: Bool.True, max_depth: 32 }

	## The alignment of a table column.
	Align : Tree.Align

	## A block:
	## - `Para(inlines)`.
	## - `Heading({ level, id, content })`: `id` is "" when ids are off or the slug is empty.
	## - `Rule`.
	## - `Code({ info, text })`: `info` is the whole info string, decoded; `text` ends with no line end.
	## - `Html(text)`: an HTML block as written; the reader decides what to do with it.
	## - `Quote(blocks)`.
	## - `List({ ordered, start, tight, items })`: each item is a list of blocks; `start` is 1 for a bullet list.
	## - `Table({ aligns, head, rows })`: each row has one cell for each column.
	## Equal (`==`) and JSON methods are derived.
	Block : Tree.Block

	## An inline:
	## - `Text(text)`: adjacent text is one `Text`; entities and escapes are decoded.
	## - `Code(text)`, `Soft` (a line end in a paragraph; the reader shows a space or a line end), `Hard`.
	## - `Emph(inlines)`, `Strong(inlines)`.
	## - `Link({ dest, title, content, auto })`: `dest` is as written (escapes and references
	##   decoded, not percent-encoded, not checked); `auto` says how an autolink was made.
	## - `Image({ src, title, alt })`: `alt` is the plain text.
	## - `Html(text)`: an inline HTML tag as written.
	## Equal (`==`) and JSON methods are derived.
	Inline : Tree.Inline

	## The blocks of a text. Never fails. Link reference definitions are resolved and removed.
	## Front matter and boink holes are not read.
	parse : Str, Md.Opts -> List(Md.Block)
	parse = |text, opts| Tree.parse(text, opts)

	## The text of inlines with no markup (alt text, heading ids, search).
	plain : List(Md.Inline) -> Str
	plain = |items| Tree.plain(items)

	## The GitHub heading slug of `text`: ASCII letters in lower case; digits, `-` and `_`
	## kept; each space, tab or line end a `-`; other ASCII characters left out; other
	## characters kept.
	slug : Str -> Str
	slug = |text| Slug.slug(text.to_utf8())
}
