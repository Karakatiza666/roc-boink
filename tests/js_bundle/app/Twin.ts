import { lines } from '@acme/lines';
import { label } from './lib/label.js';

type Props = { n: number };

export default (node: HTMLElement, props: Props) => {
  node.title = label;
  return lines(node, props);
};
