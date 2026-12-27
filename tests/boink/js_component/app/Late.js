window.lateLoads = (window.lateLoads ?? 0) + 1;
await new Promise((done) => (window.lateGo = done));
export default (node, props) => {
  window.lateStarts = (window.lateStarts ?? 0) + 1;
  node.textContent = `late ${props.n}`;
};
