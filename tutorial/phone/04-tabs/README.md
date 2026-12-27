# 4. Tabs

Many apps have a bar at the bottom that switches between parts of the app. Declare a `tabs` value in the root layout, `routes/Layout.boink`, to add one.

```html
<script lang="roc">
import mobile.Mobile
import Route

tabs : List(Mobile.Tab(Route))
tabs = [
	{ route: Index, title: "Home", icon: "house" },
	{ route: Search, title: "Search", icon: "magnifyingglass" },
]
</script>

<column>
	{@render children()}
</column>
```

Each record has the route of the first page of a tab, a title and an icon. The pages appear where `{@render children()}` is. The pages themselves do not change.

Every tab has its own stack. Home and Search both push a note, and the note opens in the tab that you are in. Switch to the other tab and back: your screens and what you typed are still there.

A tab also owns the URLs below its own. A push of `/search/...` from Home would switch to Search. `/notes/1` is below no tab, so it opens in the current tab.

The icon names and the rules for Back are in [Tabs](../../../docs/GUIDE.md#tabs).

## Try it

- Add a third tab: a page in `routes/profile/Page.boink` and `{ route: Profile, title: "Profile", icon: "person" }`.
- Open a note in Home, go to Search, type something, and tap Home again.

Next: [5. Device](../05-device)
