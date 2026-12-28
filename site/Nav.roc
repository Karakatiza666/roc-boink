## The groups, sections and pages of the site, in order. The menus, the sidebars, previous and
## next, the exported URLs and the check of links come from this list.
##
## The group `boink` is the language, which each platform has: the other groups are the platforms. A
## reader chooses a platform, and reads its pages and those of `boink` as one list, its own first.
## A page of `boink` has one address for all platforms. Which one is chosen is an attribute of
## `<html>` (www/site.js), and CSS shows what is there for it (`data-for`, app.css).
##
## A page is `(slug, title)`. It is in the list before it is written: it has no link and no URL
## until its file is there. `Written.pages` has the files; build.mjs makes it.
import Written

Nav :: {}.{
	Group : { slug : Str, name : Str, covers : Str, sections : List(Section) }
	Section : { name : Str, pages : List((Str, Str)) }

	## A page, its group and its section. `path` is `""` for a page that is not written.
	Entry : { group : Str, section : Str, slug : Str, title : Str, path : Str }

	## A track of the tutorial.
	Track : { slug : Str, name : Str, covers : Str, sections : List({ name : Str, lessons : List((Str, Str, Str)) }) }

	## A lesson, its track and its section. `number` counts in the track, from 1.
	Lesson : { track : Str, section : Str, slug : Str, title : Str, dir : Str, path : Str, number : U64 }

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
						("javascript-components", "JavaScript components"),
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

	## The tracks of the tutorial. A lesson is `(slug, title, directory in tutorial/)`; the directory has
	## its text, README.md, and its files. To add a lesson, add its line (README.md). build.mjs reads the
	## lines too (lessons.mjs), so keep each in this form.
	tutorial : List(Track)
	tutorial = [
		{
			slug: "basics",
			name: "Basics",
			covers: "One concept at a time, then more templates.",
			sections: [
				{
					name: "The basics",
					lessons: [
						("hello", "Hello", "basics/01-hello"),
						("state", "State", "basics/02-state"),
						("handlers", "Handlers", "basics/03-handlers"),
						("context", "Context", "basics/04-ctx"),
						("inputs", "Inputs", "basics/05-inputs"),
						("if", "If", "basics/06-if"),
						("each", "Each", "basics/07-each"),
						("derived-values", "Derived values", "basics/08-derived"),
						("match", "Match", "basics/09-match"),
						("components", "Components", "basics/10-components"),
						("bindable-props", "Bindable props", "basics/11-bindable"),
						("slots", "Slots", "basics/12-slots"),
						("await", "Await", "basics/13-await"),
						("styles", "Styles", "basics/14-styles"),
						("testing", "Testing", "basics/15-testing"),
					],
				},
				{
					name: "Templates",
					lessons: [
						("public-script", "Public script", "templates/01-public-script"),
						("list-edits", "List edits", "templates/02-list-edits"),
						("reducers", "Reducers", "templates/03-reducers"),
						("snippets", "Snippets", "templates/04-snippets"),
						("trees", "Trees", "templates/05-trees"),
						("lazy-lists", "Lazy lists", "templates/06-lazy-lists"),
						("view-from-data", "A view from data", "templates/07-render-data"),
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
					lessons: [
						("fetch", "Fetch", "web/01-fetch"),
						("storage", "Storage", "web/02-storage"),
						("address", "Address", "web/03-address"),
						("keys", "Keys", "web/04-keys"),
						("server-rendering", "Server rendering", "web/05-ssr"),
						("deploy", "Deploy", "web/06-deploy"),
					],
				},
				{
					name: "Routes",
					lessons: [
						("pages", "Pages", "routes/01-pages"),
						("params", "Params", "routes/02-params"),
						("layouts", "Layouts", "routes/03-layouts"),
						("search", "Search", "routes/04-search"),
						("guards", "Guards", "routes/05-guards"),
					],
				},
				{
					name: "Assets",
					lessons: [
						("static-files", "Static files", "assets/01-static-files"),
						("shell", "Your own shell", "assets/02-shell"),
						("images", "Images", "assets/03-images"),
						("bundled-files", "Bundled files", "assets/04-bundled"),
						("build-roc", "Build.roc", "assets/05-build-roc"),
						("markdown", "Markdown", "assets/06-markdown"),
						("javascript-components", "JavaScript components", "assets/07-javascript-components"),
					],
				},
				{
					name: "Data",
					lessons: [
						("loads", "Loads", "data/01-loads"),
						("dependent-loads", "Dependent loads", "data/02-dependent-loads"),
						("effects", "Effects", "data/03-effects"),
						("forms", "Forms", "data/04-forms"),
						("persist", "Persist", "data/05-persist"),
						("workers", "Workers", "data/06-workers"),
					],
				},
				{
					name: "Motion",
					lessons: [
						("transitions", "Transitions", "motion/01-transitions"),
						("lists", "Lists", "motion/02-lists"),
						("springs", "Springs", "motion/03-springs"),
						("loops", "Loops", "motion/04-loops"),
						("time-line", "Time line", "motion/05-timeline"),
					],
				},
			],
		},
		{
			slug: "blitz",
			name: "Blitz",
			covers: "A native window that shows HTML and CSS.",
			sections: [
				{
					name: "The window",
					lessons: [
						("first-window", "Your first window", "blitz/01-first-window"),
						("same-view", "The same view", "blitz/02-same-view"),
						("from-the-web", "From the web", "blitz/03-from-the-web"),
						("dialogs", "Dialogs", "blitz/04-dialogs"),
						("keyboard", "Keyboard", "blitz/05-keyboard"),
						("menus", "Menus", "blitz/06-menus"),
						("windows", "More windows", "blitz/07-windows"),
					],
				},
				{
					name: "The computer",
					lessons: [
						("files", "Files", "blitz/08-files"),
						("clipboard", "Clipboard and programs", "blitz/09-clipboard"),
						("settings", "Keep settings", "blitz/10-settings"),
						("images", "Images", "blitz/11-images"),
					],
				},
				{
					name: "The app",
					lessons: [
						("pages", "Pages", "blitz/12-pages"),
						("testing", "Testing", "blitz/13-testing"),
						("release", "A release build", "blitz/14-release"),
					],
				},
			],
		},
		{
			slug: "dvui",
			name: "DVUI",
			covers: "Windows, long lists, menus, files and drawing.",
			sections: [
				{
					name: "The window",
					lessons: [
						("first-window", "Your first window", "dvui/01-first-window"),
						("layout", "Rows and columns", "dvui/02-layout"),
						("style", "Style with CSS", "dvui/03-style"),
						("fields", "Fields", "dvui/04-fields"),
						("long-lists", "Long lists", "dvui/05-long-lists"),
						("tables", "Tables", "dvui/06-tables"),
					],
				},
				{
					name: "The desktop",
					lessons: [
						("keys", "Keyboard shortcuts", "dvui/07-keys"),
						("menus", "Menus", "dvui/08-menus"),
						("dialogs", "Dialogs and toasts", "dvui/09-dialogs"),
						("windows", "A second window", "dvui/10-windows"),
						("files", "Files", "dvui/11-files"),
					],
				},
				{
					name: "Pictures",
					lessons: [
						("images", "Images", "dvui/12-images"),
						("drawing", "Draw on a canvas", "dvui/13-drawing"),
					],
				},
				{
					name: "The app",
					lessons: [
						("testing", "Testing", "dvui/14-testing"),
						("release", "A release build", "dvui/15-release"),
					],
				},
			],
		},
		{
			slug: "macos",
			name: "MacOS",
			covers: "AppKit controls, lists, files and motion.",
			sections: [
				{
					name: "The window",
					lessons: [
						("first-window", "Your first window", "macos/01-first-window"),
						("layout", "Stacks", "macos/02-layout"),
						("look", "The look of the system", "macos/03-look"),
						("controls", "Controls", "macos/04-controls"),
						("lists", "Lists", "macos/05-lists"),
						("shortcuts", "Keyboard shortcuts", "macos/06-shortcuts"),
					],
				},
				{
					name: "The computer",
					lessons: [
						("files", "Files", "macos/07-files"),
						("settings", "Keep settings", "macos/08-settings"),
						("motion", "Motion", "macos/09-motion"),
						("workers", "Work in the background", "macos/10-workers"),
					],
				},
				{
					name: "The app",
					lessons: [
						("testing", "Testing", "macos/11-testing"),
						("app-bundle", "A release build", "macos/12-app-bundle"),
					],
				},
			],
		},
		{
			slug: "mobile",
			name: "Mobile",
			covers: "Screens, controls, tabs and device features.",
			sections: [
				{
					name: "Phone",
					lessons: [
						("first-app", "First app", "phone/01-first-app"),
						("controls", "Controls", "phone/02-controls"),
						("stack", "Stack", "phone/03-stack"),
						("tabs", "Tabs", "phone/04-tabs"),
						("device", "Device", "phone/05-device"),
					],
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

	## The group of the pages that each platform has.
	shared : Str
	shared = "boink"

	platforms : List(Group)
	platforms = Nav.docs.keep_if(|g| g.slug != Nav.shared)

	## The rows of the two menus. The menus are live, so what they read is in the wasm: these are
	## constants, which Roc makes when it compiles, so the pages of the groups stay out. A platform
	## of the docs counts its pages and the shared ones.
	docs_rows : List(Row)
	docs_rows = Nav.platforms.map(to_row).map(|r| { ..r, pages: r.pages + Nav.entries(Nav.group(Nav.shared)).len() })

	tutorial_rows : List(Row)
	tutorial_rows = Nav.tutorial.map(
		|t| {
			all = Nav.lessons(t)
			{ slug: t.slug, name: t.name, covers: t.covers, path: all.first().map_ok(|l| l.path) ?? "", pages: all.len() }
		},
	)

	## The lessons of a track, in order.
	lessons : Track -> List(Lesson)
	lessons = |t|
		t.sections.join_map(|s| s.lessons.map(|l| (s.name, l))).map_with_index(
			|(section, (slug, title, dir)), i| { track: t.slug, section, slug, title, dir, path: "/tutorial/${t.slug}/${slug}", number: i + 1 },
		)

	track : Str -> Track
	track = |slug| Nav.tutorial.find_first(|t| t.slug == slug) ?? { slug, name: slug, covers: "", sections: [] }

	## The lesson of an id, `basics/each`.
	lesson : Str -> Lesson
	lesson = |id|
		Nav.tutorial.join_map(Nav.lessons).find_first(|l| "${l.track}/${l.slug}" == id) ?? { track: "", section: "", slug: "", title: "", dir: "", path: "", number: 0 }

	## The lessons before and after a lesson in its track.
	lessons_beside : Str -> { before : List(Lesson), after : List(Lesson) }
	lessons_beside = |id| {
		l = Nav.lesson(id)
		all = Nav.lessons(Nav.track(l.track))
		{ before: all.keep_if(|x| x.number + 1 == l.number), after: all.keep_if(|x| x.number == l.number + 1) }
	}

	## The parameters of the exported lessons.
	lesson_params : List({ track : Str, slug : Str })
	lesson_params = Nav.tutorial.join_map(Nav.lessons).map(|l| { track: l.track, slug: l.slug })

	## The parameters of the exported pages. The start page has its own route.
	params : List({ group : Str, slug : Str })
	params = Nav.docs.join_map(Nav.entries).keep_if(|e| e.path != "" and e.path != "/").map(|e| { group: e.group, slug: e.slug })

	## The written pages before and after a page, for a reader of the platform `chosen`: its pages, then the shared ones. A page of another platform has no neighbors.
	beside : Str, Str -> { before : List(Entry), after : List(Entry) }
	beside = |id, chosen| {
		all = Nav.entries(Nav.group(chosen)).concat(Nav.entries(Nav.group(Nav.shared))).keep_if(|x| x.path != "")
		match all.find_first_index(|x| "${x.group}/${x.slug}" == id) {
			Ok(at) => { before: all.take_first(at).take_last(1), after: all.drop_first(at + 1).take_first(1) }
			Err(_) => { before: [], after: [] }
		}
	}
}

to_row : Nav.Group -> Nav.Row
to_row = |g| { slug: g.slug, name: g.name, covers: g.covers, path: Nav.start(g), pages: Nav.entries(g).len() }
