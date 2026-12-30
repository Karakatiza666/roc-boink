---
description: "Set one CSS property of an element from a value with style:property."
---

`style:property={value}` sets one CSS property of an element from a Roc value.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { width : U64, color : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { width: 40, color: "tomato" }
</script>

<main>
	<div
		style="height: 12px"
		style:width={"${width.to_str()}%"}
		style:background-color={color}
		style:--accent={color}
	></div>
	<button onclick={|_| width = width + 10}>Wider</button>
	<button onclick={|_| color = "teal"}>Teal</button>
</main>
```

## The form

The name is a CSS property as CSS writes it, such as `background-color`, or a custom property, `--accent`. The value is a `Str` or a number. Put the unit in the string: `style:width={"${n.to_str()}px"}`. A number alone suits properties with no unit, such as `opacity`.

The braces are needed. `style:color="red"` is the error `STYLE`. Write fixed values in `style="..."`, which an element can have as well.

Each directive sets its one property. A value from the model cannot add more declarations.

Boink checks the form of the name, not whether CSS has such a property, so a misspelled name compiles and does nothing.

## Which to use

| Need | Use |
|---|---|
| A value that varies, such as a width or a position | `style:` |
| A style that is on or off | [`class:`](/docs/boink/class) |
| A rule for many elements | CSS on [the web](/docs/web/css) or [Blitz](/docs/blitz/css) |

A custom property from `style:` is a good way to give a value to your CSS rules.

## Other platforms

`style:` works on the web and Blitz. DVUI, macOS and phones have no CSS properties, so it is the error `UNKNOWN DIRECTIVE`. There, set the attributes of the element, such as [the props of a DVUI widget](/docs/dvui/styling).
