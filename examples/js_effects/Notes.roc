import core.Js

Notes :: [].{
	Db : [Db]
	Note : { id : Str, text : Str }

	## Opens the store `name` at `version`. The handle is the open database.
	open : Js.Call({ name : Str, version : U32 }, Js.Handle(Notes.Db), [Blocked, Failed(Str)])
	open = Js.call("Notes.open")

	## Saves a note. A note with the id of an old one replaces it.
	put : Js.Call({ db : Js.Handle(Notes.Db), note : Notes.Note }, {}, [Quota])
	put = Js.call("Notes.put")

	## All the notes of the store.
	all : Js.Call({ db : Js.Handle(Notes.Db) }, List(Notes.Note), [Never])
	all = Js.call("Notes.all")

	## The id of each note that another tab saves.
	changes : Js.Events({ name : Str }, Str, [Never])
	changes = Js.events("Notes.changes")
}
