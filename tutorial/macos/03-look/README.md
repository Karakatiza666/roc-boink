# 3. The look of the system

You do not style a macOS app with CSS. You name what a text or color means, and macOS chooses the value, also in dark mode.

```html
<vstack spacing={12} padding={All(20)} align={Fill} width={AtLeast(320)}>
	<hstack spacing={8}>
		<image symbol={if online "checkmark.circle.fill" else "xmark.circle.fill"} color={if online Green else Red} text-style={Title1} />
		<text text-style={Title1} weight={Semibold}>{if online "Online" else "Offline"}</text>
	</hstack>
	<box fill={ControlBackground} border={Line({ color: Separator, width: 1 })} radius={8} padding={All(12)}>
		<vstack spacing={4}>
			<text text-style={Headline}>Server</text>
			<text design={Monospaced}>192.168.0.10</text>
			<text text-style={Caption1} color={SecondaryLabel}>Home network</text>
		</vstack>
	</box>
	<button onclick={|_| online = !online}>Switch</button>
</vstack>
```

`text-style` picks a text style of macOS, such as `Title1`, `Headline` or `Caption1`. `weight` changes how bold the text is. `design={Monospaced}` gives each character the same width.

A color such as `SecondaryLabel`, `Separator` or `Green` is a color of the system. It has a light and a dark value. For a color of your own, write both: `Adaptive({ light: 0x24404b, dark: 0x9fc3cf })`.

`<image>` shows an SF Symbol, the icon set of Apple. `symbol` is its name, and it takes a `color` and a `text-style`.

`<box>` draws a rounded fill and border around one child. Put a stack inside it to hold several elements.

The attributes take Roc values, so a hole, `{...}`, can contain an `if`.

## Try it

- Write `color={Grey}` on the last text and run `boink check app.roc`. Read the hint.
- Turn on dark mode in System Settings while the app runs.

Next: [4. Controls](../04-controls)
