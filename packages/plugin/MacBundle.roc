## What `boink bundle` writes into the `Info.plist` of the `.app` of a macOS app (`macos` of
## `Build`). Each call is optional, and the flags of `boink bundle` win over the value. The other
## platforms ignore it. It needs boink 0.0.10 or later: an older boink ignores it and does not say it.
##
## ```roc
## macos: MacBundle.none
## 	.name("Notes")
## 	.id("com.example.notes")
## 	.version("1.2.0", "7")
## 	.document_types([{ name: "Plain text", types: ["public.plain-text"], extensions: ["txt"], role: Editor, rank: Alternate }])
## 	.plain_http(["printer.local"])
## 	.sandbox([Network, PickedFiles])
## ```
MacBundle :: {
	texts : List({ key : Str, value : Str }),
	documents : List({ name : Str, types : List(Str), extensions : List(Str), role : [Viewer, Editor], rank : [Alternate, Default, Owner] }),
	hosts : List(Str),
	dock : Bool,
	sandboxed : [No, Yes(List(MacBundle.Entitlement))],
}.{

	## What the App Sandbox lets the app do (`sandbox`).
	Entitlement : [Network, Server, PickedFiles, PickedFilesReadOnly, Downloads, RememberedFiles, Printing, Camera, Microphone]

	## Nothing is set.
	none : MacBundle
	none = { texts: [], documents: [], hosts: [], dock: Bool.True, sandboxed: No }

	## The name of the `.app`, in the menu bar and of the program in it.
	name : MacBundle, Str -> MacBundle
	name = |m, v| { ..m, texts: put(m.texts, "name", v) }

	## The bundle identifier, such as `com.example.notes`.
	id : MacBundle, Str -> MacBundle
	id = |m, v| { ..m, texts: put(m.texts, "id", v) }

	## The version and the build number, such as `"1.2.0", "7"`.
	version : MacBundle, Str, Str -> MacBundle
	version = |m, v, b| { ..m, texts: put(put(m.texts, "version", v), "build", b) }

	copyright : MacBundle, Str -> MacBundle
	copyright = |m, v| { ..m, texts: put(m.texts, "copyright", v) }

	## A category of the App Store, such as `public.app-category.productivity`.
	category : MacBundle, Str -> MacBundle
	category = |m, v| { ..m, texts: put(m.texts, "category", v) }

	## Why the app records from the microphone, such as `"Notes records your voice memos."`.
	## macOS shows it when it asks the user. An app with `Grant.microphone` must have it.
	microphone_usage : MacBundle, Str -> MacBundle
	microphone_usage = |m, v| { ..m, texts: put(m.texts, "microphone_usage", v) }

	## The same for the camera, which `Grant.camera` needs.
	camera_usage : MacBundle, Str -> MacBundle
	camera_usage = |m, v| { ..m, texts: put(m.texts, "camera_usage", v) }

	## The oldest macOS that opens the app. It is `15.0` by default, and cannot be lower.
	minimum_macos : MacBundle, Str -> MacBundle
	minimum_macos = |m, v| { ..m, texts: put(m.texts, "minimum_macos", v) }

	## The language of the app, a BCP 47 tag such as `de` or `pt-BR`. The default is `en`.
	language : MacBundle, Str -> MacBundle
	language = |m, v| { ..m, texts: put(m.texts, "language", v) }

	## The scheme of the app's links, such as `notes`.
	url_scheme : MacBundle, Str -> MacBundle
	url_scheme = |m, v| { ..m, texts: put(m.texts, "url_scheme", v) }

	## The files that the app opens. `types` are UTIs (`public.plain-text`) or `audio`, `image`,
	## `video`; `extensions` are file name endings without the dot. At most 16 entries.
	document_types : MacBundle, List({ name : Str, types : List(Str), extensions : List(Str), role : [Viewer, Editor], rank : [Alternate, Default, Owner] }) -> MacBundle
	document_types = |m, v| { ..m, documents: v }

	## The hosts that the app may reach with `http://` (not `https://`).
	plain_http : MacBundle, List(Str) -> MacBundle
	plain_http = |m, v| { ..m, hosts: v }

	## `Bool.False`: no Dock icon and no menu bar, for an app that lives in the menu bar.
	dock_icon : MacBundle, Bool -> MacBundle
	dock_icon = |m, v| { ..m, dock: v }

	## Run the app in the App Sandbox with these entitlements. `sandbox([])` is the sandbox
	## with no entitlement.
	sandbox : MacBundle, List(Entitlement) -> MacBundle
	sandbox = |m, v| { ..m, sandboxed: Yes(v) }

	## The parts as text, for the plugin platform's `macos` reply. `texts` has one entry for each
	## call of a text value, in the order of the last calls.
	parts : MacBundle -> { texts : List({ key : Str, value : Str }), documents : List({ name : Str, types : List(Str), extensions : List(Str), role : Str, rank : Str }), plain_http : List(Str), dock_icon : Bool, sandboxed : Bool, entitlements : List(Str) }
	parts = |m| {
		documents = m.documents.map(
			|d| {
				role = match d.role {
					Viewer => "Viewer"
					Editor => "Editor"
				}
				rank = match d.rank {
					Alternate => "Alternate"
					Default => "Default"
					Owner => "Owner"
				}
				{ name: d.name, types: d.types, extensions: d.extensions, role, rank }
			},
		)
		(sandboxed, entitlements) = match m.sandboxed {
			No => (Bool.False, [])
			Yes(list) => (Bool.True, list.map(entitlement_name))
		}
		{ texts: m.texts, documents, plain_http: m.hosts, dock_icon: m.dock, sandboxed, entitlements }
	}
}

## The tag as its name, which boink reads.
entitlement_name : MacBundle.Entitlement -> Str
entitlement_name = |e| match e {
	Network => "Network"
	Server => "Server"
	PickedFiles => "PickedFiles"
	PickedFilesReadOnly => "PickedFilesReadOnly"
	Downloads => "Downloads"
	RememberedFiles => "RememberedFiles"
	Printing => "Printing"
	Camera => "Camera"
	Microphone => "Microphone"
}

put : List({ key : Str, value : Str }), Str, Str -> List({ key : Str, value : Str })
put = |texts, key, value| texts.keep_if(|t| t.key != key).append({ key, value })

expect MacBundle.none.parts() == { texts: [], documents: [], plain_http: [], dock_icon: Bool.True, sandboxed: Bool.False, entitlements: [] }
expect MacBundle.none.name("A").id("b.c").name("B").parts().texts == [{ key: "id", value: "b.c" }, { key: "name", value: "B" }]
expect MacBundle.none.version("1.2", "7").parts().texts == [{ key: "version", value: "1.2" }, { key: "build", value: "7" }]
expect MacBundle.none.copyright("c").category("d").minimum_macos("16").language("de").url_scheme("n").parts().texts.len() == 5
expect MacBundle.none.microphone_usage("m").camera_usage("c").parts().texts == [{ key: "microphone_usage", value: "m" }, { key: "camera_usage", value: "c" }]
expect MacBundle.none.plain_http(["a.local"]).dock_icon(Bool.False).parts() == { texts: [], documents: [], plain_http: ["a.local"], dock_icon: Bool.False, sandboxed: Bool.False, entitlements: [] }
expect MacBundle.none.document_types([{ name: "T", types: ["image"], extensions: [], role: Viewer, rank: Owner }]).parts().documents == [{ name: "T", types: ["image"], extensions: [], role: "Viewer", rank: "Owner" }]
expect MacBundle.none.sandbox([]).parts().sandboxed
expect MacBundle.none.sandbox([Network, Camera]).parts().entitlements == ["Network", "Camera"]
