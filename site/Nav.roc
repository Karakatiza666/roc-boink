## The platforms, sections and pages of the site, in order. The menus, the sidebar, previous and
## next, the exported URLs and the check of links come from this list.
##
## A page is `(id, title)`. The id is its group and its slug, `web/ssr`. The group is a platform, or
## `boink` for a page that all platforms share. A reader chooses a platform, and reads its pages and
## the shared ones as one list. A shared page has one address for all platforms. Which one is chosen
## is an attribute of `<html>` (www/site.js), and CSS shows what is there for it (`data-for`, app.css).
##
## A page is in the list before it is written: it has no link and no URL until its file is there.
## `Written.pages` has the files; build.mjs makes it. When a page moves, add its old address to
## redirects.mjs.
import Written

Nav :: {}.{
	## `without`: the shared pages about a feature that the platform does not have at all. They are not in its
	## list, and say so to its reader. A page about a feature that works in part stays in the list.
	Platform : { slug : Str, name : Str, covers : Str, without : List(Str) }
	Section : { name : Str, pages : List((Str, Str)) }

	## A page, its group and its section. `path` is `""` for a page that is not written. `on` has the
	## platforms whose list has the page, and `of` is `on` as `data-for` wants it: `""` for all platforms.
	Entry : { id : Str, group : Str, section : Str, title : Str, path : Str, on : List(Str), of : Str }

	## A track of the tutorial.
	Track : { slug : Str, name : Str, covers : Str, sections : List({ name : Str, lessons : List((Str, Str, Str)) }) }

	## A lesson, its track and its section. `number` counts in the track, from 1.
	Lesson : { track : Str, section : Str, slug : Str, title : Str, dir : Str, path : Str, number : U64 }

	## A row of a menu of the header.
	Row : { slug : Str, name : Str, covers : Str, path : Str, pages : U64 }

	## The platforms, in the order of the Docs menu. The scripts read the lines too (nav.mjs), so keep each
	## on one line. An id in `without` that is no shared page stops the build.
	platforms : List(Platform)
	platforms = [
		{ slug: "web", name: "Web", covers: "WASM apps, server rendering and static hosting.", without: ["boink/notifications", "boink/sqlite", "boink/tcp"] },
		{ slug: "blitz", name: "Blitz", covers: "HTML and CSS views in native windows.", without: ["boink/sqlite", "boink/files", "boink/tcp", "boink/region"] },
		{ slug: "dvui", name: "DVUI", covers: "GPU-drawn desktop apps with native widgets.", without: ["boink/style", "boink/files", "boink/tcp", "boink/region"] },
		{ slug: "macos", name: "MacOS", covers: "Native AppKit apps written as templates.", without: ["boink/class", "boink/style", "boink/boink-frame", "boink/games"] },
		{ slug: "mobile", name: "Mobile", covers: "Android and iOS apps with native elements.", without: ["boink/notifications", "boink/class", "boink/style", "boink/boink-window", "boink/boink-frame", "boink/games", "boink/keys", "boink/sqlite", "boink/files", "boink/tcp", "boink/region"] },
	]

	## The sections of the docs with the pages of all platforms, in the order of the sidebar. A reader
	## sees those of one platform and the shared ones that it has, so a title may come back on another platform
	## only (check.mjs). The scripts read the lines of the pages too, so keep each in this form.
	sections : List(Section)
	sections = [
		{
			name: "Introduction",
			pages: [
				("boink/overview", "Overview"),
				("web/getting-started", "Getting started"),
				("web/dev-mode", "Dev mode"),
				("blitz/getting-started", "Getting started"),
				("blitz/dev-mode", "Dev mode"),
				("dvui/getting-started", "Getting started"),
				("dvui/first-hour", "Your first hour"),
				("dvui/dev-mode", "Dev mode"),
				("macos/getting-started", "Getting started"),
				("macos/dev-mode", "Dev mode"),
				("mobile/getting-started", "Getting started"),
				("mobile/dev-mode", "Dev mode"),
				("mobile/android-device", "Android device"),
				("mobile/ios-simulator", "iOS simulator"),
				("boink/boink-files", ".boink files"),
				("boink/editors", "Editors"),
			],
		},
		{
			name: "Model and handlers",
			pages: [
				("boink/model", "The model"),
				("boink/handlers", "Handlers"),
				("boink/ctx", "ctx"),
				("boink/derived-values", "Derived values"),
				("boink/props", "Props"),
				("boink/bindable-props", "Bindable props"),
				("boink/reducers", "Reducers"),
				("boink/list-edits", "List edits"),
			],
		},
		{
			name: "Template syntax",
			pages: [
				("boink/basic-markup", "Basic markup"),
				("boink/if", "{#if ...}"),
				("boink/each", "{#each ...}"),
				("boink/key", "{#key ...}"),
				("boink/match", "{#match ...}"),
				("boink/await", "{#await ...}"),
				("boink/snippet", "{#snippet ...}"),
				("boink/render-view", "{@render ...}"),
				("boink/render-slot", "{#render ...}"),
				("boink/const", "{@const ...}"),
				("boink/bind", "bind:"),
				("boink/events", "on events"),
				("boink/keys", "Key syntax"),
				("boink/transition", "transition:"),
				("boink/in-out", "in: and out:"),
				("boink/animate", "animate:"),
				("boink/class", "class:"),
				("boink/style", "style:"),
			],
		},
		{
			name: "App",
			pages: [
				("web/spa", "Single-page apps"),
				("web/assets", "Assets and index.html"),
				("web/routing", "URLs and history"),
				("web/events", "Keys and pointer"),
				("web/http", "fetch and CORS"),
				("web/storage", "localStorage and tabs"),
				("web/javascript-effects", "JavaScript effects"),
				("web/javascript-components", "JavaScript components"),
				("web/custom-elements", "Custom elements"),
			],
		},
		{
			name: "Interface",
			pages: [
				("blitz/html-css", "HTML elements"),
				("blitz/form-fields", "Form fields"),
				("blitz/dialogs", "Modal dialogs"),
				("blitz/keyboard", "Keyboard"),
				("dvui/templates", "DVUI elements"),
				("dvui/layout", "Layout"),
				("dvui/routes", "Routes in a window"),
				("dvui/keys", "Keys and shortcuts"),
				("dvui/lazy-lists", "Lazy lists"),
				("macos/templates", "AppKit elements"),
				("macos/events", "AppKit events"),
				("macos/menus", "Menu bar"),
				("macos/toolbar", "Toolbar"),
				("macos/panes", "Split views and panes"),
				("macos/windows", "Windows"),
				("macos/dialogs", "Dialogs and sheets"),
				("macos/menu-bar-apps", "Menu bar apps"),
				("macos/lazy-lists", "Lazy lists"),
				("macos/animation", "Core Animation"),
				("mobile/elements", "Phone elements"),
				("mobile/controls", "Controls"),
				("mobile/progress", "Busy and progress"),
				("mobile/animation", "Phone animation"),
			],
		},
		{
			name: "Navigation",
			pages: [
				("mobile/stack", "Native stack and Back"),
				("mobile/tabs", "Tabs"),
				("mobile/sheets", "Sheets and covers"),
				("mobile/links", "Links into the app"),
			],
		},
		{
			name: "Styling",
			pages: [
				("web/css", "<style> and CSS files"),
				("web/tailwind", "Tailwind classes"),
				("blitz/css", "<style> and CSS"),
				("dvui/styling", "CSS and themes"),
			],
		},
		{
			name: "Special elements",
			pages: [
				("boink/boink-effect", "<boink:effect>"),
				("boink/boink-window", "<boink:window>"),
				("boink/boink-every", "<boink:every>"),
				("boink/boink-frame", "<boink:frame>"),
				("boink/boink-media", "<boink:media>"),
				("boink/boink-title", "<boink:title>"),
				("web/boink-head", "<boink:head>"),
				("boink/boink-leave", "<boink:leave>"),
				("boink/boink-persist", "<boink:persist>"),
				("web/boink-port", "<boink:port>"),
			],
		},
		{
			name: "Runtime",
			pages: [
				("boink/shared-state", "Shared state"),
				("boink/tasks", "Tasks"),
				("boink/effects", "Effects and lifetime"),
				("boink/loads", "Loads and the cache"),
				("boink/http", "HTTP"),
				("boink/storage", "Storage"),
				("boink/sqlite", "SQLite"),
				("boink/tcp", "TCP and TLS"),
				("boink/files", "Folders and files"),
				("boink/clipboard", "Clipboard"),
				("boink/random-bytes", "Random bytes and hashes"),
				("boink/region", "Region formats"),
				("boink/media", "Camera, microphone, playback"),
				("boink/forms", "Forms"),
				("boink/routing", "Routing"),
			],
		},
		{
			name: "Server",
			pages: [
				("web/ssr", "Server rendering"),
				("web/app-server", "Your own server"),
				("web/basic-webserver", "basic-webserver"),
			],
		},
		{
			name: "System",
			pages: [
				("boink/system", "Open, environment and programs"),
				("boink/grants", "Grants"),
				("boink/notifications", "Notifications"),
				("blitz/system", "Files and programs"),
				("blitz/notifications", "Desktop.notify!"),
				("blitz/no-gpu", "No usable GPU"),
				("dvui/system", "Files and programs"),
				("macos/workers", "pf.Worker"),
				("mobile/share", "Share, copy, haptics"),
			],
		},
		{
			name: "Ship",
			pages: [
				("web/release", "Release build"),
				("web/static-export", "Static export"),
				("web/deploy", "Deploying routes"),
				("web/many-apps", "Many apps in one site"),
				("web/single-file", "One HTML file"),
				("blitz/release", "Release bundle"),
				("dvui/release", "Release"),
				("macos/bundle", "Build a .app bundle"),
				("mobile/icon", "Launch screen and icon"),
				("mobile/store", "Ship to a store"),
			],
		},
		{
			name: "Misc",
			pages: [
				("boink/testing", "Testing"),
				("dvui/testing", "Test scripts"),
				("macos/specs", "Specs"),
				("dvui/troubleshooting", "Troubleshooting"),
				("boink/plugins", "Plugins and Markdown"),
				("boink/packages", "Shared packages"),
				("boink/gpu", "Workers and GPU"),
				("boink/games", "Games with rocconstein"),
			],
		},
		{
			name: "Reference",
			pages: [
				("dvui/differences", "Differences from web"),
				("boink/command", "The boink command"),
				("boink/template-language", "Template language"),
				("boink/messages", "Compiler messages"),
				("boink/limits", "Engine limits"),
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

	## The pages of all platforms, in order.
	entries : List(Entry)
	entries = Nav.sections.join_map(
		|s| s.pages.map(
			|(id, title)| {
				group = id.split_on("/").first() ?? ""
				on = Nav.platforms.keep_if(|p| group == p.slug or (group == Nav.shared and !p.without.contains(id))).map(|p| p.slug)
				of = if (on.len() == Nav.platforms.len()) "" else Str.join_with(on, " ")
				{ id, group, section: s.name, title, path: Nav.path(id), on, of }
			},
		),
	)

	## The page of an id, `boink/each`.
	page : Str -> Entry
	page = |id| Nav.entries.find_first(|e| e.id == id) ?? { id: "", group: "", section: "", title: "", path: "", on: [], of: "" }

	platform_name : Str -> Str
	platform_name = |slug| Nav.platforms.find_first(|p| p.slug == slug).map_ok(|p| p.name) ?? ""

	## The file of a written page.
	file : Str -> Str
	file = |id| Written.pages.find_first(|w| w.id == id).map_ok(|w| w.file) ?? ""

	## The group of the pages that all platforms share.
	shared : Str
	shared = "boink"

	## The rows of the two menus. The menus are live, so what they read is in the wasm: these are
	## constants, which Roc makes when it compiles, so the pages stay out. A platform counts its own
	## pages, and its link goes to the first one that is written.
	docs_rows : List(Row)
	docs_rows = Nav.platforms.map(
		|p| {
			own = Nav.entries.keep_if(|e| e.group == p.slug)
			{ slug: p.slug, name: p.name, covers: p.covers, path: own.find_first(|e| e.path != "").map_ok(|e| e.path) ?? "", pages: own.len() }
		},
	)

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
	params = Nav.entries.keep_if(|e| e.path != "" and e.path != "/").map(|e| { group: e.group, slug: e.id.drop_prefix("${e.group}/") })

	## The platforms that a shared page is not for.
	missing_on : Str -> List(Platform)
	missing_on = |id| Nav.platforms.keep_if(|p| p.without.contains(id))

	## The written pages before and after a page in the list of the platform `chosen`. A page that is not in
	## it has no neighbors.
	beside : Str, Str -> { before : List(Entry), after : List(Entry) }
	beside = |id, chosen| {
		all = Nav.entries.keep_if(|e| e.path != "" and e.on.contains(chosen))
		match all.find_first_index(|e| e.id == id) {
			Ok(at) => { before: all.take_first(at).take_last(1), after: all.drop_first(at + 1).take_first(1) }
			Err(_) => { before: [], after: [] }
		}
	}
}

expect Nav.page("boink/each").of == ""
expect Nav.page("web/ssr").of == "web"
expect Nav.page("boink/boink-window").of == "web blitz dvui macos"
expect Nav.missing_on("boink/style").map(|p| p.slug) == ["dvui", "macos", "mobile"]
expect Nav.beside("boink/class", "macos") == { before: [], after: [] }
