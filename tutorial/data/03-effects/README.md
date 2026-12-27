# 3. Effects

This lesson builds a search box with an effect. A search box should search while you type, but not on every letter, and an old answer must never replace a newer one. You could start a task from the input's handler. An **effect** is shorter. It runs because a value changed, no matter who changed it.

```html
<input bind:value={query} />
<boink:effect at={hits} run={|io, w| search!(query, io, w)} />
<boink:effect do={|ctx| Router.replace!(ctx, "/?q=${Router.encode_segment(query)}")} />
```

An effect draws nothing. The first one has `run`, a task:

```html
search! : Str, Io({}), Writer(List(Str)) => Try({}, Http.Error)
search! = |query, io, w| {
	io.sleep!(300)?
	names : List(Str)
	names = Http.get("/fruits.json").send!(io, Http.as_json({}))?
	w.write!(|_| names.keep_if(|name| name.contains(query)))
	Ok({})
}
```

It starts when the page appears. The task reads `query`, so each time `query` changes, Boink cancels the old task and starts a new one. That gives you two things:

- **A debounce**, so the search waits until you stop typing. The task sleeps first. A letter within 300 ms cancels the sleep, and no request is sent.
- **No old answers**. A letter during the request cancels the request.

`at={hits}` names the only place the task may write, and `w` is the writer for it. `w.write!` takes a function from the old value to the new one.

The second effect has `do`, for a command that ends at once, such as putting the query in the address, moving the focus or writing to the log. It also runs at the start and again when a value that it reads changes. It cannot wait and it cannot write the model. `Router.replace!` is from [Address](../../web/03-address).

A real server would do the filtering. Here the task gets a file from `www` and filters it itself, so the filter is case-sensitive. Try `Gra`.

Use an effect only when nothing else fits. For a value that follows from the model, use a script function. To respond to a click, use a handler. To show a value from a server, use a load. The guide has [the whole list and the rules](../../../docs/GUIDE.md#effects-boinkeffect).

## Try it

- Open the Network tab and type `Gra` quickly. You see one request. Remove the `sleep!` line and type again. You see a request for each letter, and Boink cancels the ones that did not finish in time.
- Give the input `id="q"` and add `<boink:effect do={|ctx| ctx.focus!("#q")} />`. It reads nothing, so it runs once, and the box has the focus when the page opens.
- Make the task read what it writes. Replace `search!(query, io, w)` with `search!("${query}${hits.len().to_str()}", io, w)`. boink rejects the app with EFFECT CYCLE, because the effect would start itself again.

Next: [4. Forms](../04-forms)
