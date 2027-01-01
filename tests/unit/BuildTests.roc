import plugin.Build
import plugin.Web
import plugin.Server
import plugin.MacBundle

## `Build`, `Web`, `Server` and `MacBundle` (packages/plugin): the defaults of a `Build.roc` that names no `web`,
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

# No `server` and no `apps` by default.
expect {
	b = Build.{}
	b.server.parts().file == "" and b.apps.len() == 0
}

# `server` and `apps` given alone keep the other defaults.
expect {
	b = Build.{ server: Server.roc("server.roc").answers(Paths(["/api"])), apps: ["shop/app.roc"] }
	b.server.parts() == { file: "server.roc", all: Bool.False, paths: ["/api"], env: [], output: "build/server" } and b.apps == ["shop/app.roc"] and b.web.parts().path == "dist"
}

# No `macos` by default, and one given alone keeps the other defaults.
expect Build.{}.macos.parts() == MacBundle.none.parts()

expect {
	b = Build.{ macos: MacBundle.none.id("com.example.n").dock_icon(Bool.False) }
	b.macos.parts().texts == [{ key: "id", value: "com.example.n" }] and !b.macos.parts().dock_icon and b.web.parts().path == "dist"
}
