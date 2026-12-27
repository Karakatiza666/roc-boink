---
title: The start
---

<script lang="roc" component>
Binds : { likes : U64 }
</script>

# Written in Markdown

A paragraph of plain text, long enough to be left out of the wasm by itself.

It has been liked **{likes}** times.

<button onclick={|_| likes = likes + 1}>Like</button>
