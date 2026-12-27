app [build] {
	md: "../../plugins/markdown/main.roc",
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import plugin.Web
import md.Markdown

# The site goes to dist/ and is served under `/export`. `.export` renders each page into its HTML
# file. Put the address of your host in `origin` (or leave it out: then there are no canonical
# links and no sitemap.xml).
build : Build
build = Build.{
	web: Web.site("dist").base("/export").export({ origin: "https://example.com" }),
	plugins: [
		BoinkPlugin.use(
			Markdown.plugin,
			{
				holes: Bool.True,
				folder: "content",
				# Links in Markdown do not get the base of the site by themselves.
				link: |to| if (to.starts_with("/")) Ok("/export${to}") else Ok(to),
			},
		),
	],
}
