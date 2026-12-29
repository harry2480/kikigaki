import { element } from './dom.js';
import { parse } from './lib/markdown.js';

/** ノートを要素にする。HTMLは文字のまま出す。 @param {string} source */
export function markdown(source) {
	return element('div', { className: 'note' }, ...blocks(parse(source)));
}

/** @param {import("./lib/markdown.js").Block[]} content @returns {Node[]} */
export function blocks(content) {
	return content.map((block) => {
		if (block.type === 'heading') return element(block.level <= 2 ? 'h3' : 'h4', {}, block.text);
		if (block.type === 'list') {
			return element('ul', {}, ...block.items.map((item) => element('li', {}, item)));
		}
		return element('p', {}, block.text);
	});
}
