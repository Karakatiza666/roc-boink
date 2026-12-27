<script lang="roc" component>
Binds : { n : U64 }
</script>

# The guide

The first text of the guide ONLYHTML, with *marks* and `code`, long enough to be a static part.

Try it: <Counter label="In a sentence" bind:n={n} /> and read on in the guide.

- The first item ONLYHTML of a Markdown list, with a text that is longer than sixty-four bytes.
- An item with a counter: <Counter label="In an item" bind:n={n} />

<Counter label="Between blocks" bind:n={n} />

| Name | What |
|---|---|
| one | A table ONLYHTML in the guide |
| two | Its second row, with a text |

```roc
x = "code ONLYHTML in the guide"
```
