// A web component: five stars. Its property `value` is the number of full stars.
class StarRating extends HTMLElement {
	#value = 0;

	constructor() {
		super();
		this.attachShadow({ mode: 'open' });
		for (let n = 1; n <= 5; n++) {
			const star = document.createElement('button');
			star.textContent = '★';
			star.setAttribute('aria-label', `${n} of 5`);
			star.addEventListener('click', () => {
				this.value = n;
				this.dispatchEvent(new Event('change'));
			});
			this.shadowRoot.append(star);
		}
		this.value = 0;
	}

	get value() {
		return this.#value;
	}

	set value(count) {
		this.#value = count;
		[...this.shadowRoot.children].forEach((star, i) => (star.style.color = i < count ? 'darkorange' : 'silver'));
	}
}
customElements.define('star-rating', StarRating);

export default 'star-rating';
