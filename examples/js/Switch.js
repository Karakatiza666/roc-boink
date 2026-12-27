// A web component. boink reads the last line and uses the element in place of <Switch>.
class MySwitch extends HTMLElement {
  #box = Object.assign(document.createElement('input'), { type: 'checkbox' });

  constructor() {
    super();
    const label = document.createElement('label');
    label.append(this.#box, document.createElement('slot'));
    this.attachShadow({ mode: 'open' }).append(label);
    this.#box.addEventListener('change', () => this.dispatchEvent(new Event('change')));
  }

  get checked() {
    return this.#box.checked;
  }

  set checked(on) {
    this.#box.checked = on;
  }
}
customElements.define('my-switch', MySwitch);

export default 'my-switch';
