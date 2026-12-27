import plugin.Build
import plugin.Web

## `Build` and `Web` (packages/plugin): the defaults of a `Build.roc` that names no `web`,
## and the builder.
BuildTests :: [].{}

# An empty `Build.{}`: no plugin, a site in `dist` at base `/` with Path URLs.
expect {
	b = Build.{}
	b.plugins.len() == 0 and b.web.parts() == { shape: "site", path: "dist", base: "/", urls: "path", exports: Bool.False, origin: "" }
}

# A `web` given alone keeps the default (no) plugins.
expect {
	b = Build.{ web: Web.single("app.html").urls(Hash) }
	b.plugins.len() == 0 and b.web.parts() == { shape: "single", path: "app.html", base: "/", urls: "hash", exports: Bool.False, origin: "" }
}

# The builder: each call changes one part.
expect Web.site("out").base("/docs").parts() == { shape: "site", path: "out", base: "/docs", urls: "path", exports: Bool.False, origin: "" }
