# 5. Guards

A guard redirects users away from a page that they may not see, and `<boink:leave>` stops them from leaving a page by accident.

A page can have a `guard`. It reads the params and the layouts, and returns `Show` or a `Redirect` to another page. `routes/diary/Page.boink`:

```roc
guard : {}, { root : RoutesLayout.Model } -> [Show, Redirect(Route)]
guard = |_params, layouts| if (layouts.root.user == "") Redirect(Login) else Show
```

The first argument is the params, which are `{}` here. The second has the state of each layout around the page. `RoutesLayout.Model` is the type of the root layout's model.

A redirect replaces the URL, so Back does not return to the guarded page. Boink checks the guard again after a change. For example, "Log out" on the diary sends you to the login page at once. A guard hides a page, but it is not security, so your server must check who asks for data.

`<boink:leave>` protects work that is not saved:

```html
<boink:leave when={text != ""} />
```

While `when` is true, a link or the Back button does not leave the page. The navigation waits in `nav.held`, and the page shows a question:

```html
{#if held(nav)}
	<p>
		Throw away what you wrote?
		<button onclick={|_, ctx| Router.proceed!(ctx, nav)}>Discard</button>
		<button onclick={|_, ctx| Router.stay!(ctx, nav)}>Stay</button>
	</p>
{/if}
```

`Router.proceed!` completes the waiting navigation, and `Router.stay!` cancels it. When you reload or close the tab, the browser asks with its own question.

Read more in [GUIDE: Guards](../../../docs/GUIDE.md#guards) and [Holding a leave](../../../docs/GUIDE.md#holding-a-leave-boinkleave).

## Try it

- Log out, then type `/diary` in the address bar.
- Write something, then press Back. Try "Stay", then "Discard".
- Write something, then reload. Then write again and click "Log out": a guard's redirect is not held.

Next: [Assets, 1. Static files](../../assets/01-static-files)
