import { lines } from '@acme/lines';
import '@acme/lines/lines.css';

export default (node, props) => {
  // The stylesheet has its effect before the component starts.
  node.className = 'acme-lines';
  node.dataset.width = getComputedStyle(node).width;
  return lines(node, props);
};
