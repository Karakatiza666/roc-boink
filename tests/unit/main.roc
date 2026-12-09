## Expects that need both packages: the test backend checks of views built
## with `Html` (layer 3) on the core (layer 2). Not part of a release.
package [AppTests, CtxTyping, MarkupTests, NameTests, SharedTests, StyleTests, TestHostTests, TodoMvc, UrlTests] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}
