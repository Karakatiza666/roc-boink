app [build] {
	md: "../plugins/markdown-mermaid/main.roc",
	pf: platform "../platforms/plugin/main.roc",
	plugin: "../packages/plugin/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import plugin.Web
import md.MarkdownMermaid
import Links
import Site
import Tokens
import "MdH2.boink" as h2 : Str
import "MdH3.boink" as h3 : Str
import "MdP.boink" as p : Str
import "MdUl.boink" as ul : Str
import "MdOl.boink" as ol : Str
import "MdLi.boink" as li : Str
import "MdTable.boink" as table : Str
import "MdTh.boink" as th : Str
import "MdTd.boink" as td : Str
import "MdA.boink" as a : Str
import "MdCode.boink" as code : Str
import "MdCodeBlock.boink" as code_block : Str
import "MdNote.boink" as note : Str
import "MdArticle.boink" as article : Str

# The elements of a page are the `Md*.boink` components: `Static` copies their markup into each
# page when the site builds, so they cost nothing in the browser.
build : Build
build = Build.{
	web: Web.site("dist").base(Site.base).export({ origin: Site.origin }),
	plugins: [
		BoinkPlugin.use(
			MarkdownMermaid.plugin,
			{
				holes: Bool.True,
				folder: "content",
				elements: {
					article: Static("MdArticle", article),
					h2: Static("MdH2", h2),
					h3: Static("MdH3", h3),
					p: Static("MdP", p),
					ul: Static("MdUl", ul),
					ol: Static("MdOl", ol),
					li: Static("MdLi", li),
					table: Static("MdTable", table),
					th: Static("MdTh", th),
					td: Static("MdTd", td),
					a: Static("MdA", a),
					code: Static("MdCode", code),
					code_block: Static("MdCodeBlock", code_block),
					blockquote: Static("MdNote", note),
				},
				link: Links.check,
				highlight: Tokens.highlight,
			},
		),
	],
}
