# 5. Device

A phone app can use things of the phone: the share sheet, the clipboard, a short buzz, a system alert. This page also shows an image from the network.

```html
<image src="https://raw.githubusercontent.com/Karakatiza666/roc-boink/master/assets/icons/icon-512.png" width={Fixed(160)} aria-label="The Boink logo" />
<button onclick={|_, ctx| Mobile.share!(ctx, link)}>Share</button>
<button onclick={|_, ctx| {
	Mobile.copy!(ctx, link)
	Mobile.haptic!(ctx, Success)
}}>Copy</button>
```

`<image src=...>` loads a remote image, which must be `https`. The phone keeps it, keyed by its URL, so give a changed image a new URL. `aria-label` is what a screen reader says.

`Mobile.share!` opens the share sheet, `Mobile.copy!` puts text on the clipboard, and `Mobile.haptic!` gives a short haptic feedback. The kinds are `Tap`, `Success`, `Warning` and `Error`. These need the `ctx` of the handler.

```html
{#if asked}
	<dialog title="Remove your like?" onclose={|_| asked = Bool.False}>
		<button role="cancel" onclick={|_| asked = Bool.False}>Keep</button>
		<button role="destructive" onclick={|_| { asked = Bool.False
			liked = Bool.False }}>Remove</button>
	</dialog>
{/if}
```

A `<dialog>` is a system alert that shows for as long as it is on the page, so `{#if}` opens and closes it. Its buttons are the choices. Back sends `close`, so handle `onclose` too.

See [Dialogs](../../../docs/GUIDE.md#dialogs), [Images on a phone](../../../docs/GUIDE.md#images-on-a-phone) and [Share, copy, haptics](../../../docs/GUIDE.md#share-copy-haptics-and-the-app-state-on-a-phone).

## Try it

- Give the phone a `Warning` buzz when the like is removed. The handler then takes `|_, ctx|`.
- Change the image URL to one that does not exist. A broken-image mark shows.

When your app is ready for other people, read [Ship a phone app to a store](../../../docs/GUIDE.md#ship-a-phone-app-to-a-store).
