## The conversions of a typed `bind:` (docs/BOINK_SCHEMA.md 16.10). boink picks one from the
## type of the bound field: a field holds every value its input can produce.
##
## | Input | Field type | Model to screen | Screen to model |
## |---|---|---|---|
## | text, number, date | `Bind.Entry(t)` | `entry_text` | `entry` |
## | range, color | a type with `from_str`, `to_str` | `to_str` | `value` |
## | select, option values | the options' type | `option_key` | `option` |
## | `select multiple` | `List(t)` | each option's `selected` | `options` |
## | macOS dropdown, segmented with `values` | the values' type | `choice_title` | `choice` |
Bind :: [].{

	## What a text-entry input holds when the field wants a typed value: `""` is `Empty`,
	## a text `t` reads is `Ok`, and any other text is kept as `Bad(text)`, so the field keeps
	## showing what was typed. A number input with bad text gives `Bad("")`: the browser
	## hides that text. Read it as plain Roc: `qty ?? 1`; write it as `qty = Ok(5)`.
	Entry(t) : Try(t, [Empty, Bad(Str)])

	## The text of a text-entry input as an `Entry(t)`.
	entry : Str -> Bind.Entry(t) where [t.from_str : Str -> Try(t, _e)]
	entry = |text| {
		T : t
		trimmed = text.trim()
		if text == "\u(15)" {
			# The web runtime's marker of a number input with bad text (`validity.badInput`).
			Err(Bad(""))
		} else if trimmed.is_empty() {
			Err(Empty)
		} else {
			match T.from_str(trimmed) {
				Ok(v) => Ok(v)
				Err(_) => Err(Bad(text))
			}
		}
	}

	## The text an `Entry(t)` field shows.
	entry_text : Bind.Entry(t) -> Str where [t.to_str : t -> Str]
	entry_text = |e|
		match e {
			Ok(v) => v.to_str()
			Err(Empty) => ""
			Err(Bad(text)) => text
		}

	## An input that always gives a value of the type (range, color): the old value stays on
	## a text the type does not read, which only a wrong field type gives.
	value : Str, t -> t where [t.from_str : Str -> Try(t, _e)]
	value = |text, old| {
		T : t
		T.from_str(text) ?? old
	}

	## A select's choice: the DOM value is the option's place among `options` (template order).
	option : Str, List(t), t -> t
	option = |text, opts, old|
		match U64.from_str(text) {
			Ok(n) => opts.get(n) ?? old
			Err(_) => old
		}

	## The choices of a `select multiple`: the places, joined by `,`, in option order.
	options : Str, List(t) -> List(t)
	options = |text, opts|
		text.split_on(",").keep_oks(|p| U64.from_str(p)).keep_oks(|n| opts.get(n))

	## The place of `v` among `options` as the option's DOM value ("" when none matches).
	option_key : List(t), t -> Str where [t.is_eq : t, t -> Bool]
	option_key = |opts, v|
		match opts.find_first_index(|o| o == v) {
			Ok(n) => n.to_str()
			Err(_) => ""
		}

	## A pop-up's or segmented control's choice (macOS `choices` and `values`, two lists of one
	## length): the value at the place of the chosen title; the old value for a title that is not
	## listed. A title that is listed twice stands for its first place.
	choice : Str, List(Str), List(t), t -> t
	choice = |text, titles, vals, old|
		match titles.find_first_index(|x| x == text) {
			Ok(n) => vals.get(n) ?? old
			Err(_) => old
		}

	## The title that shows `v`: the one at the place of `v` among `values` ("" when none).
	choice_title : List(Str), List(t), t -> Str where [t.is_eq : t, t -> Bool]
	choice_title = |titles, vals, v|
		match vals.find_first_index(|o| o == v) {
			Ok(n) => titles.get(n) ?? ""
			Err(_) => ""
		}
}

expect {
	plans : List([Free, Pro, Team])
	plans = [Free, Pro, Team]
	titles = ["Free", "Pro", "Team"]
	Bind.choice("Pro", titles, plans, Free) == Pro and Bind.choice("x", titles, plans, Team) == Team and Bind.choice_title(titles, plans, Team) == "Team" and Bind.choice_title(titles, [Free], Pro) == ""
}
expect Bind.entry("42") == Ok(42.U8)
expect Bind.entry(" 42 ") == Ok(42.U8)
expect {
	r : Bind.Entry(I64)
	r = Bind.entry("")
	r == Err(Empty)
}
expect {
	r : Bind.Entry(U8)
	r = Bind.entry("1.")
	r == Err(Bad("1."))
}
expect {
	r : Bind.Entry(U8)
	r = Bind.entry("300")
	r == Err(Bad("300")) and Bind.entry_text(r) == "300"
}
expect Bind.entry_text(Ok(2.5.Dec)) == "2.5"
expect {
	r : Bind.Entry(I64)
	r = Bind.entry("\u(15)")
	r == Err(Bad("")) and Bind.entry_text(r) == ""
}
expect Bind.value("30", 5.I64) == 30 and Bind.value("x", 5.I64) == 5
expect Bind.value("0.25", 1.F64) == 0.25
expect {
	plans : List([Free, Pro, Team])
	plans = [Free, Pro, Team]
	Bind.option("2", plans, Free) == Team and Bind.option("9", plans, Pro) == Pro and Bind.option_key(plans, Pro) == "1"
}
expect {
	plans : List([Free, Pro, Team])
	plans = [Free, Pro]
	Bind.option_key(plans, Team) == ""
}
expect {
	plans : List([Free, Pro, Team])
	plans = [Free, Pro, Team]
	Bind.options("0,2", plans) == [Free, Team] and Bind.options("", plans) == []
}
