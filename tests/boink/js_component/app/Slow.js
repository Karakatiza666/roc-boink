// A lazy loader defines the element only after the page has loaded.
setTimeout(() => customElements.define('slow-tag', class extends HTMLElement {}), 1500);

export default 'slow-tag';
