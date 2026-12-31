import { label } from '../label.js';

export default (node: HTMLElement, props: { n: number }) => {
  const update = ({ n }: { n: number }) => (node.textContent = `${label} ${n}`);
  update(props);
  return { update };
};
