## Expects that need both packages: the test backend checks of views built
## with `Html` (layer 3) on the core (layer 2), and the expects of the validation
## package `valid`. Not part of a release.
package [AppTests, BuildTests, FormTests, FormUrlTests, CodecTests, MsgPackTests, CtxTyping, MarkupTests, NameTests, RouterTests, SharedTests, StyleTests, TestHostTests, TodoMvc, UrlTests, ValidTests] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	valid: "../../packages/valid/main.roc",
	plugin: "../../packages/plugin/main.roc",
}
