app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import TodoPage
import pf.Env
import pf.Stdout
import playwright.Playwright exposing [assert!]

# The hole calls of one keydown in the new-todo field and in a todo's edit field. Each
# key is sent as a keydown event alone (no input event), so `app.stats.calls` counts the
# keydown's update only. The template's keydowns are statements (docs/BOINK_RUN_WRITES.md
# 16): each act reports the arms that ran, so a key that runs no arm writes nothing and
# calls no hole, and Escape writes only `todos.editing` and `todos.draft`. TODOMVC_KEY_CALLS
# (scripts/boink-e2e.sh) holds the counts of the template; without it the test checks the
# behavior only.
#
# The count checks of the TodoMVC behavior tests stay here, now that those are specs
# (examples/todomvc/specs/, SP5d): the allocations of an add and of a toggle
# (`TodoPage.allocs!`, tests/e2e/alloc_limits.txt), the hole calls of typing in an edit field
# (TODOMVC_EDIT_CALLS, set by scripts/boink-e2e.sh) and the "all" report (`labels`).
main! = |_args| {
	{ browser, page } = TodoPage.open!({})?

	TodoPage.add!(page, "First")?
	TodoPage.add!(page, "Second")?
	TodoPage.allocs!(page, "todomvc.add")?
	page.find(".new-todo").fill!("Third")?
	key_a = key!(page, ".new-todo", "a")?
	assert!(page.find_all(".todo-list li").has_count(2)) ? |e| KeyAShouldAddNothing(Str.inspect(e))
	enter = key!(page, ".new-todo", "Enter")?
	assert!(page.find_all(".todo-list li").has_count(3)) ? |e| EnterShouldAdd(Str.inspect(e))
	assert!(page.find(TodoPage.label(3)).has_text("Third")) ? |e| AddedTodoShouldBeLast(Str.inspect(e))
	assert!(page.find(".new-todo").has_value("")) ? |e| InputShouldClear(Str.inspect(e))

	edit_input = "${TodoPage.row(1)} .edit"
	TodoPage.edit!(page, 1)?
	key_x = key!(page, edit_input, "x")?
	assert!(page.find("${TodoPage.row(1)}.editing").is_visible()) ? |e| KeyXShouldKeepEditing(Str.inspect(e))
	page.find(edit_input).fill!("Thrown away")?
	# Typing in the field writes the todo's `draft`. With the read sets of the template at
	# their depth (docs/BOINK_WRITES.md W3) the toggle-all hole and the "clear completed"
	# `{#if}`, which read `todos.done`, are not called, nor the row's holes that read its
	# other fields (AW13): TODOMVC_EDIT_CALLS (scripts/boink-e2e.sh).
	edit_calls = page.evaluate!("String(app.stats.calls)")?
	match Env.var_str!("TODOMVC_EDIT_CALLS") {
		Ok(want) if want != edit_calls => Err(EditCalls(edit_calls, want))
		_ => Ok({})
	}?
	escape = key!(page, edit_input, "Escape")?
	assert!(page.find_all(".todo-list li.editing").is_empty()) ? |e| EscapeShouldEndEditing(Str.inspect(e))
	assert!(page.find(TodoPage.label(1)).has_text("First")) ? |e| EscapeShouldKeepTheTitle(Str.inspect(e))

	TodoPage.edit!(page, 1)?
	assert!(page.find(edit_input).has_value("First")) ? |e| EscapeShouldResetTheDraft(Str.inspect(e))
	page.find(edit_input).fill!(" Renamed ")?
	commit = key!(page, edit_input, "Enter")?
	assert!(page.find_all(".todo-list li.editing").is_empty()) ? |e| CommitShouldEndEditing(Str.inspect(e))
	assert!(page.find(TodoPage.label(1)).has_text("Renamed")) ? |e| CommitShouldSaveTheTitle(Str.inspect(e))

	TodoPage.edit!(page, 1)?
	page.find(edit_input).fill!("  ")?
	drop = key!(page, edit_input, "Enter")?
	assert!(page.find_all(".todo-list li").has_count(2)) ? |e| EmptyCommitShouldDrop(Str.inspect(e))
	assert!(page.find(TodoPage.label(1)).has_text("Second")) ? |e| OtherTodosShouldStay(Str.inspect(e))

	page.find(TodoPage.toggle(1)).check!()?
	assert!(page.find_all(".todo-list li.completed").has_count(1)) ? |e| ToggleShouldComplete(Str.inspect(e))
	TodoPage.allocs!(page, "todomvc.toggle")?
	TodoPage.labels!(page, "todomvc")?

	calls = "a ${key_a}, Enter ${enter}, x ${key_x}, Escape ${escape}, commit ${commit}, drop ${drop}"
	Stdout.line!("key calls: ${calls}")?
	match Env.var_str!("TODOMVC_KEY_CALLS") {
		Ok(want) if want != calls => Err(KeyCalls(calls, want))
		_ => Ok({})
	}?

	TodoPage.close!(browser, page)
}

## Send one keydown event to the element of `sel` and return the hole calls of its update.
key! = |page, sel, k| {
	js =
		\\(() => {
		\\    const el = document.querySelector('${sel}');
		\\    if (!el) return 'ElementNotFound';
		\\    el.dispatchEvent(new KeyboardEvent('keydown', {key: '${k}', bubbles: true}));
		\\    return String(app.stats.calls);
		\\})()
	got = page.evaluate!(js)?
	if got == "ElementNotFound" {
		Err(NoElement(sel))
	} else {
		Ok(got)
	}
}

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
