---
title: Markdown pages
---

<script lang="roc" component>
Binds : { likes : U64 }
</script>

# Written in markdown

This page is *markdown*. It has been liked **{likes}** times.

<button onclick={|_| likes = likes + 1}>Like</button>

{#if likes > 2}
You like it a lot.
{/if}
