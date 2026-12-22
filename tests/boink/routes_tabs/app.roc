app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Routes

# Tabs (NV11): the root layout's `tabs` gives each tab its own stack. No tab has an entry before the
# host's first `tab` event. The expects drive the port `boink.nav` as the host does.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

at : Str -> TestHost(Model)
at = |url| TestHost.start(view, Routes.start("${url}\n0\nada"))

navs : TestHost(Model), List(Str) -> TestHost(Model)
navs = |h, es| es.fold(h, |acc, e| acc.fire_on("port", 0, "port", e))

sizes : TestHost(Model) -> List(U64)
sizes = |h| h.model().tabs.map(|t| t.stack.len())

# Before the first `tab` event no tab has an entry; the event mounts the tab with its first entry.
expect {
	h0 = at("/")
	h = navs(h0, ["tab\n0\n0\n/"])
	t = h.html()
	sizes(h0) == [0, 0] and sizes(h) == [1, 0] and t.contains("<tab title=\"Home\" selected><image asset=\"house\"></image><stack><screen data-boink-out=\"screen\" present=\"push\"><column><text>home") and t.contains("<tab title=\"Profile\"><image asset=\"person\"></image><stack></stack></tab>") and h.lawful()
}

# Each tab keeps its stack and its page state; a tab mounts at its first selection and then stays.
expect {
	h = navs(navs(at("/"), ["tab\n0\n0\n/"]).fire_on("#open", 0, "click", ""), ["push\n1\n/posts/3", "tab\n1\n0\n/profile"]).fire_on("#like", 0, "click", "")
	h2 = navs(h, ["push\n1\n/profile/edit", "tab\n0\n1\n/posts/3", "pop\n0\n/", "tab\n1\n1\n/profile/edit"])
	t = h2.html()
	sizes(h) == [2, 1] and sizes(h2) == [1, 2] and h2.model().tab == 1 and h2.model().nav.url == "/profile/edit" and t.contains("home opened 1 url / at 0") and t.contains("profile likes 1 url /profile at 0") and t.contains("edit url /profile/edit at 1") and h2.lawful()
}

# The start tab of a link to another tab: only that tab has an entry.
expect {
	h = navs(at("/profile/edit"), ["tab\n1\n0\n/profile/edit"])
	sizes(h) == [0, 1] and h.model().route == ProfileEdit and h.html().contains("<tab title=\"Profile\" selected>")
}

# A held navigation ends when its tab is left: the page asks nothing when it shows again.
expect {
	h = navs(at("/"), ["tab\n0\n0\n/", "push\n1\n/posts/1", "held\npop\n0\n/", "tab\n1\n0\n/profile", "tab\n0\n1\n/posts/1"])
	h.model().nav.held == None and h.model().nav.url == "/posts/1"
}
