## The groups, sections and pages of the site, in order. The menus, the sidebars, previous and
## next, the exported URLs and the check of links come from this list.
##
## A page is `(slug, title)`. It is in the list before it is written: it has no link and no URL
## until its file is there. `Written.pages` has the files; build.mjs makes it.
import Written

Nav :: {}.{
	Group : { slug : Str, name : Str, covers : Str, sections : List(Section) }
	Section : { name : Str, pages : List((Str, Str)) }

	## A page, its group and its section. `path` is `""` for a page that is not written.
	Entry : { group : Str, section : Str, slug : Str, title : Str, path : Str }

	## A row of a menu of the header.
	Row : { slug : Str, name : Str, covers : Str, path : Str, pages : U64 }

	docs : List(Group)
	docs = [
		{
			slug: "boink",
			name: "Boink",
			covers: "The language: model, handlers and templates.",
			sections: [
				{
					name: "Introduction",
					pages: [
						("overview", "Overview"),
						("getting-started", "Getting started"),
						("boink-files", ".boink files"),
						("editors", "Editors"),
					],
				},
				{
					name: "Model and handlers",
					pages: [
						("model", "The model"),
						("handlers", "Handlers"),
						("ctx", "ctx"),
						("derived-values", "Derived values"),
						("props", "Props"),
						("bindable-props", "Bindable props"),
						("reducers", "Reducers"),
						("list-edits", "List edits"),
					],
				},
				{
					name: "Template syntax",
					pages: [
						("basic-markup", "Basic markup"),
						("if", "{#if ...}"),
						("each", "{#each ...}"),
						("key", "{#key ...}"),
						("match", "{#match ...}"),
						("await", "{#await ...}"),
						("snippet", "{#snippet ...}"),
						("render-view", "{@render ...}"),
						("render-slot", "{#render ...}"),
						("const", "{@const ...}"),
						("bind", "bind:"),
						("events", "on events"),
						("transition", "transition:"),
						("in-out", "in: and out:"),
						("animate", "animate:"),
						("class", "class:"),
						("style", "style:"),
					],
				},
				{
					name: "Styling",
					pages: [
						("css", "<style> and CSS files"),
						("tailwind", "Tailwind classes"),
						("custom-elements", "Custom elements"),
					],
				},
				{
					name: "Special elements",
					pages: [
						("boink-effect", "<boink:effect>"),
						("boink-window", "<boink:window>"),
						("boink-every", "<boink:every>"),
						("boink-frame", "<boink:frame>"),
						("boink-media", "<boink:media>"),
						("boink-title", "<boink:title>"),
						("boink-head", "<boink:head>"),
						("boink-leave", "<boink:leave>"),
						("boink-persist", "<boink:persist>"),
						("boink-port", "<boink:port>"),
						("boink-key", "<boink:key>"),
					],
				},
				{
					name: "Runtime",
					pages: [
						("shared-state", "Shared state"),
						("tasks", "Context: ctx and tasks"),
						("effects", "Effects and lifetime"),
						("loads", "Loads and the cache"),
						("http", "HTTP"),
						("storage", "Storage"),
						("forms", "Forms"),
						("routing", "Routing"),
					],
				},
				{
					name: "Misc",
					pages: [
						("testing", "Testing"),
						("dev-mode", "Dev mode"),
						("plugins", "Plugins and Markdown"),
						("gpu", "GPU compute and workers"),
						("games", "Games with rocconstein"),
					],
				},
				{
					name: "Reference",
					pages: [
						("command", "The boink command"),
						("template-language", "Template language"),
						("messages", "Compiler messages"),
						("limits", "Engine limits"),
					],
				},
			],
		},
		{
			slug: "web",
			name: "Web",
			covers: "WASM apps, server rendering and static hosting.",
			sections: [
				{
					name: "Start",
					pages: [
						("getting-started", "Getting started"),
						("spa", "SPA on the web platform"),
						("dev-mode", "Dev mode"),
					],
				},
				{
					name: "App",
					pages: [
						("routing", "Routing"),
						("http", "HTTP"),
						("storage", "Storage"),
						("events", "Events and keys"),
						("assets", "Assets and your own shell"),
					],
				},
				{
					name: "Server",
					pages: [
						("ssr", "Server rendering and hydration"),
						("basic-webserver", "SPA with basic-webserver"),
					],
				},
				{
					name: "Ship",
					pages: [
						("release", "Release build"),
						("static-export", "Static export"),
						("deploy", "Deploying routes"),
						("single-file", "One HTML file"),
					],
				},
			],
		},
		{
			slug: "blitz",
			name: "Blitz",
			covers: "HTML and CSS views in native windows.",
			sections: [
				{ name: "Start", pages: [("getting-started", "Desktop on Blitz"), ("dev-mode", "Dev mode")] },
				{
					name: "Behaviour",
					pages: [
						("html-css", "HTML and CSS in a window"),
						("form-fields", "Form fields"),
						("dialogs", "Modal dialogs"),
						("keyboard", "Keyboard"),
					],
				},
				{ name: "System", pages: [("system", "Files, programs and notifications"), ("no-gpu", "No usable GPU")] },
				{ name: "Ship", pages: [("release", "Release bundle")] },
			],
		},
		{
			slug: "dvui",
			name: "DVUI",
			covers: "GPU-drawn desktop apps with native widgets.",
			sections: [
				{
					name: "Start",
					pages: [
						("getting-started", "Getting started"),
						("first-hour", "Your first hour"),
						("templates", "Templates on DVUI"),
					],
				},
				{
					name: "Concepts",
					pages: [
						("tasks", "Tasks and owners"),
						("layout", "Layout"),
						("styling", "Styling"),
						("routes", "Routes in a window"),
						("keys", "Keys"),
						("lazy-lists", "Lazy lists"),
					],
				},
				{
					name: "Reference",
					pages: [
						("differences", "What is different on DVUI"),
						("testing", "Testing"),
						("troubleshooting", "Troubleshooting"),
					],
				},
				{ name: "Ship", pages: [("release", "Release")] },
			],
		},
		{
			slug: "macos",
			name: "MacOS",
			covers: "Native AppKit apps written as templates.",
			sections: [
				{ name: "Start", pages: [("getting-started", "Getting started"), ("templates", "Templates and AppKit elements")] },
				{
					name: "Building",
					pages: [
						("events", "Events and shortcuts"),
						("lazy-lists", "Lazy lists"),
						("animation", "Animation"),
						("workers", "Workers"),
					],
				},
				{ name: "Tools", pages: [("dev-mode", "Dev mode"), ("specs", "Specs"), ("bundle", "Build a .app bundle")] },
			],
		},
		{
			slug: "mobile",
			name: "Mobile",
			covers: "Android and iOS apps with native elements.",
			sections: [
				{
					name: "Start",
					pages: [
						("getting-started", "First app"),
						("dev-mode", "Run in dev mode"),
						("android-device", "Android device"),
						("ios-simulator", "iOS simulator"),
					],
				},
				{
					name: "Interface",
					pages: [
						("elements", "Phone elements"),
						("controls", "Controls"),
						("progress", "Busy and progress"),
						("animation", "Animation"),
					],
				},
				{
					name: "Navigation",
					pages: [
						("stack", "Native stack and Back"),
						("tabs", "Tabs"),
						("sheets", "Sheets and covers"),
						("links", "Links into the app"),
					],
				},
				{
					name: "Ship",
					pages: [
						("share", "Share, copy, haptics"),
						("icon", "Launch screen and icon"),
						("store", "Ship to a store"),
					],
				},
			],
		},
	]

	## The tracks of the tutorial. No lesson has a page yet.
	tutorial : List(Group)
	tutorial = [
		{
			slug: "basics",
			name: "Basics",
			covers: "One concept at a time, then more templates.",
			sections: [
				{
					name: "The basics",
					pages: [
						("hello", "Hello"),
						("state", "State"),
						("handlers", "Handlers"),
						("context", "Context"),
						("inputs", "Inputs"),
						("if", "If"),
						("each", "Each"),
						("derived-values", "Derived values"),
						("match", "Match"),
						("components", "Components"),
						("bindable-props", "Bindable props"),
						("slots", "Slots"),
						("await", "Await"),
						("styles", "Styles"),
						("testing", "Testing"),
					],
				},
				{
					name: "Templates",
					pages: [
						("public-script", "Public script"),
						("list-edits", "List edits"),
						("reducers", "Reducers"),
						("snippets", "Snippets"),
						("trees", "Trees"),
						("lazy-lists", "Lazy lists"),
						("view-from-data", "A view from data"),
					],
				},
			],
		},
		{
			slug: "web",
			name: "Web",
			covers: "Requests, routes, assets, data and motion.",
			sections: [
				{
					name: "The web",
					pages: [
						("fetch", "Fetch"),
						("storage", "Storage"),
						("address", "Address"),
						("keys", "Keys"),
						("server-rendering", "Server rendering"),
						("deploy", "Deploy"),
						("static-export", "Static export"),
					],
				},
				{
					name: "Routes",
					pages: [("pages", "Pages"), ("params", "Params"), ("layouts", "Layouts"), ("search", "Search"), ("guards", "Guards")],
				},
				{
					name: "Assets",
					pages: [
						("static-files", "Static files"),
						("shell", "Your own shell"),
						("images", "Images"),
						("bundled-files", "Bundled files"),
						("build-roc", "Build.roc"),
						("markdown", "Markdown"),
					],
				},
				{
					name: "Data",
					pages: [
						("loads", "Loads"),
						("dependent-loads", "Dependent loads"),
						("effects", "Effects"),
						("forms", "Forms"),
						("persist", "Persist"),
						("workers", "Workers"),
					],
				},
				{
					name: "Motion",
					pages: [("transitions", "Transitions"), ("lists", "Lists"), ("springs", "Springs"), ("loops", "Loops"), ("time-line", "Time line")],
				},
			],
		},
		{ slug: "dvui", name: "DVUI", covers: "Lessons not written yet.", sections: [] },
		{ slug: "macos", name: "MacOS", covers: "Lessons not written yet.", sections: [] },
		{
			slug: "mobile",
			name: "Mobile",
			covers: "Screens, controls, tabs and device features.",
			sections: [
				{
					name: "Phone",
					pages: [("first-app", "First app"), ("controls", "Controls"), ("stack", "Stack"), ("tabs", "Tabs"), ("device", "Device")],
				},
			],
		},
	]

	## The first page of the site is also its start page: its URL is `/`.
	home : Str
	home = "boink/overview"

	## The path of a page, `""` when it is not written. `id` is `boink/each`.
	path : Str -> Str
	path = |id|
		if !Written.pages.any(|w| w.id == id) {
			""
		} else if id == Nav.home {
			"/"
		} else {
			"/docs/${id}"
		}

	## The pages of a group, in order.
	entries : Group -> List(Entry)
	entries = |g|
		g.sections.join_map(
			|s| s.pages.map(|(slug, title)| { group: g.slug, section: s.name, slug, title, path: Nav.path("${g.slug}/${slug}") }),
		)

	group : Str -> Group
	group = |slug| Nav.docs.find_first(|g| g.slug == slug) ?? { slug, name: slug, covers: "", sections: [] }

	## The page of an id, `boink/each`.
	page : Str -> Entry
	page = |id|
		Nav.docs.join_map(Nav.entries).find_first(|e| "${e.group}/${e.slug}" == id) ?? { group: "", section: "", slug: "", title: "", path: "" }

	## The file of a written page.
	file : Str -> Str
	file = |id| Written.pages.find_first(|w| w.id == id).map_ok(|w| w.file) ?? ""

	## The path of the first written page of a group, or `""`.
	start : Group -> Str
	start = |g| (Nav.entries(g).find_first(|e| e.path != "")).map_ok(|e| e.path) ?? ""

	## The rows of the two menus. The menus are live, so what they read is in the wasm: these are
	## constants, which Roc makes when it compiles, so the pages of the groups stay out.
	docs_rows : List(Row)
	docs_rows = Nav.docs.map(to_row)

	tutorial_rows : List(Row)
	tutorial_rows = Nav.tutorial.map(|g| { ..to_row(g), path: "" })

	## The parameters of the exported pages. The start page has its own route.
	params : List({ group : Str, slug : Str })
	params = Nav.docs.join_map(Nav.entries).keep_if(|e| e.path != "" and e.path != "/").map(|e| { group: e.group, slug: e.slug })

	## The written pages before and after a page in its group.
	beside : Str -> { before : List(Entry), after : List(Entry) }
	beside = |id| {
		e = Nav.page(id)
		all = Nav.entries(Nav.group(e.group))
		at = all.find_first_index(|x| x.slug == e.slug) ?? 0
		{
			before: all.take_first(at).keep_if(|x| x.path != "").take_last(1),
			after: all.drop_first(at + 1).keep_if(|x| x.path != "").take_first(1),
		}
	}
}

to_row : Nav.Group -> Nav.Row
to_row = |g| { slug: g.slug, name: g.name, covers: g.covers, path: Nav.start(g), pages: Nav.entries(g).len() }
