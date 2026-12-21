## The tests of the Markdown package (packages/markdown): the CommonMark examples through
## `Md.parse` and `SpecHtml`, and the rules of `Tree`. `roc test tests/markdown/main.roc`
## (zig build test-roc).
package
	[SpecHtml, SpecMd, TreeTest]
	{
		md: "../../packages/markdown/main.roc",
	}
