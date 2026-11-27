app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import TodoPage
import pf.Env
import playwright.Playwright exposing [assert!]

main! = |_args| {
	{ browser, page } = TodoPage.open!({})?

	TodoPage.add!(page, "Buy milk")?
	assert!(page.find(TodoPage.label(1)).has_text("Buy milk")) ? |e| TodoShouldBeListed(Str.inspect(e))
	assert!(page.find(".new-todo").has_value("")) ? |e| InputShouldClearForTheNextTodo(Str.inspect(e))
	assert!(page.find(".todo-count").has_text("1 item left")) ? |e| CountShouldBeSingular(Str.inspect(e))

	TodoPage.add!(page, "Walk the dog")?
	assert!(page.find_all(".todo-list li").has_count(2)) ? |e| BothTodosShouldBeListed(Str.inspect(e))
	assert!(page.find(TodoPage.label(2)).has_text("Walk the dog")) ? |e| NewestTodoShouldBeLast(Str.inspect(e))
	assert!(page.find(".todo-count").has_text("2 items left")) ? |e| CountShouldBePlural(Str.inspect(e))
	# The add is a shape write: the root holes it wakes, the keys hole and the 4 holes of the new todo. The kept todo is not
	# visited. With the labels of the L3 app 12, not 16: the draft, the todo count and the filter links are in scopes
	# that the add writes or misses. The TodoMVC template (examples/todomvc_tpl) calls 12 too: its keydown writes
	# `todos`, `draft` and `next_id` (docs/BOINK_RUN_WRITES.md 16).
	want = Env.var_str!("TODOMVC_ADD_CALLS") ?? "12"
	calls = page.evaluate!("String(app.stats.calls)")?
	(if calls == want Ok({}) else Err(AddShouldSkipKeptTodos(calls)))?
	TodoPage.allocs!(page, "todomvc.add")?
	TodoPage.labels!(page, "todomvc")?

	TodoPage.close!(browser, page)
}
