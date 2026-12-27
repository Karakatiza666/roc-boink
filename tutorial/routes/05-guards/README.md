# 5. Guards

Some pages are not for everyone, and some pages should not be left by accident.

A page can have a `guard`. It looks at the params and the layouts, and says `Show` or `Redirect` to another page. `routes/diary/Page.boink`:

```roc
guard : {}, { root : RoutesLayout.Model } -> [Show, Redirect(Route)]
guard = |_params, layouts| if (layouts.root.user == "") Redirect(Login) else Show
```

The first argument is the params, `{}` here. The second has the state of each layout around the page. `RoutesLayout.Model` is the type of the root layout's model.

A redirect replaces the URL, so Back does not return to the closed page. The guard is checked again after a change: "Log out" on the diary sends you to the login at once. This hides a page, but it is not security: your server must check who asks for data.

`<boink:leave>` protects work that is not saved:

```html
<boink:leave when={text != ""} />
```

While `when` is true, a link or the Back button does not leave the page. The navigation waits in `nav.held`, and the page asks:

```html
{#if held(nav)}
	<p>
		Throw away what you wrote?
		<button onclick={|_, ctx| Router.proceed!(ctx, nav)}>Discard</button>
		<button onclick={|_, ctx| Router.stay!(ctx, nav)}>Stay</button>
	</p>
{/if}
```

`Router.proceed!` does the waiting navigation, and `Router.stay!` drops it. A reload or closing the tab asks too, with the browser's own question.

More in [GUIDE: Guards](../../../docs/GUIDE.md#guards) and [Holding a leave](../../../docs/GUIDE.md#holding-a-leave-boinkleave).

## Try it

- Log out, then type `/diary` in the address bar.
- Write something, then press Back. Try "Stay", then "Discard".
- Write something, then reload. Then write again and click "Log out": a guard's redirect is not held.

Next: [Assets, 1. Static files](../../assets/01-static-files)
