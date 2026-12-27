# 2. Stacks

You make a layout from stacks inside stacks. A stack gives each child its natural size, and you say which child gets the spare room.

```html
<vstack spacing={16} padding={All(20)} align={Fill} width={AtLeast(360)}>
	<hstack spacing={12}>
		<vstack spacing={2}>
			<text text-style={Title2}>Ada Lovelace</text>
			<text>Writes programs</text>
		</vstack>
		<spacer />
		<button onclick={|_| following = !following}>{if following "Following" else "Follow"}</button>
	</hstack>
	<divider />
	<hstack spacing={8} distribution={FillEqually}>
		<button onclick={|_| note = "Message sent"}>Message</button>
		<button onclick={|_| note = "Profile shared"}>Share</button>
	</hstack>
	<text text-align={Center} width={Fill}>{note}</text>
</vstack>
```

`spacing` is the room between the children, and `padding` is the room around them. Both are numbers of points.

`align` places the children across the stack. In a `<vstack>`, the values include `Leading`, `Center`, `Trailing` and `Fill`. `align={Fill}` stretches each child to the width of the stack.

`width={AtLeast(360)}` keeps the stack at least 360 points wide. The window takes its size from the content.

Three things here decide who gets the spare room:

- `<spacer />` is empty space that grows. It pushes the button to the right edge.
- `distribution={FillEqually}` gives the two buttons the same width.
- `width={Fill}` makes an element take the spare width, so the note is centered.

`<divider />` draws a separator line. [Templates and AppKit elements](../../../site/content/macos/templates.md) lists all layout elements.

## Try it

- Add `width={Fill}` to the "Follow" button and run the app.
- Add a third button to the lower `<hstack>`.

Next: [3. The look of the system](../03-look)
