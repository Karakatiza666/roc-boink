## Expects that need both packages: the test backend checks of views built
## with `Html` (layer 3) on the core (layer 2), and the expects of the validation
## package `valid`. Not part of a release.
package
	[AppTests, BuildTests, CodecTests, CtxTyping, FormTests, FormUrlTests, InputBlockTests, MarkupTests, NameTests, RouterTests, SharedTests, SsrTests, StaticHtmlTests, StyleTests, TodoMvc, UrlTests, ValidTests]
	{
		core: "../../packages/core/main.roc",
		html: "../../packages/html/main.roc",
		plugin: "../../packages/plugin/main.roc",
		valid: "../../packages/valid/main.roc",
	}
