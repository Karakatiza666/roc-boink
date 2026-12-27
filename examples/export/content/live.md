<script lang="roc" component>
Binds : { clicks : U64 }
</script>

# A live page

This paragraph does not change, so boink leaves it out of the wasm file: it is in the HTML file of the page only.

Push the button: <Clicker label="Clicks" bind:n={clicks} /> and read on.

This paragraph does not change either. The button above is live, and the rest of the page stays as the HTML file has it.
