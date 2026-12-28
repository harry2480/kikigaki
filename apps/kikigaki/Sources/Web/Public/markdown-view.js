import { element } from './dom.js';
import { parse } from './lib/markdown.js';

/** ノートを要素にする。HTMLは文字のまま出す。 @param {string} source */
export function markdown(source) {
	return element(
		'div',
		{ className: 'markdown' },
		...parse(source).map((block) => {
			if (block.type === 'heading') {
				const tag = block.level === 1 ? 'h2' : block.level === 2 ? 'h3' : 'h4';
				return element(tag, {}, block.text);
			}
			if (block.type === 'list') {
				return element('ul', {}, ...block.items.map((item) => element('li', {}, item)));
			}
			return element('p', {}, block.text);
		}),
	);
}
