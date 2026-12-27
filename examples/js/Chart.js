// A bar chart. A click on a bar picks it. A library would stand here in place of `draw`.
const element = (name, attributes) => {
  const el = document.createElementNS('http://www.w3.org/2000/svg', name);
  for (const k in attributes) el.setAttribute(k, attributes[k]);
  return el;
};

export default (node, props, send) => {
  const draw = ({ points, picked, label }) => {
    const svg = element('svg', { width: points.length * 40, height: 100, role: 'img', 'aria-label': label });
    points.forEach(({ name, value }, i) => {
      const bar = element('rect', { x: i * 40, y: 100 - value * 10, width: 30, height: value * 10, class: picked.Bar === i ? 'picked' : '' });
      bar.append(Object.assign(element('title'), { textContent: `${name}: ${value}` }));
      bar.addEventListener('click', () => send({ picked: { Bar: i } }));
      svg.append(bar);
    });
    node.replaceChildren(svg);
  };
  draw(props);
  return { update: draw };
};
