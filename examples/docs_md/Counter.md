---
title: Counter
---

<script lang="roc" component>
# A page with state: the count is a bindable prop of the page.
Binds : { count : U64 }
</script>

# Counter

The count is {count}.

<button id="add" onclick={|_| count = count + 1}>Add one</button>

{#if count > 2}
You clicked *more than two* times.
{/if}
