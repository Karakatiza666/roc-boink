## The tests of the Markdown package (packages/markdown): the CommonMark examples through
## `Md.parse` and `SpecHtml`, the GFM table and autolink examples, and the rules of `Tree` and `Autolink`. `roc test tests/markdown/main.roc`
## (zig build test-roc).
package
	[AutolinkTest, SpecGfm, SpecHtml, SpecMd, TreeTest]
	{
		md: "../../packages/markdown/main.roc",
	}
