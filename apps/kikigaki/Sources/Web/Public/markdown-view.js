import { element } from './dom.js';
import { citations } from './lib/cite.js';
import { bolds, parse } from './lib/markdown.js';

/** 根拠の印を、押せるものにする。 @typedef {(citation: import("./lib/cite.js").Citation) => Node} Cite */

/**
 * ノートを要素にする。HTMLは文字のまま出す。
 * @param {string} source @param {Cite} [cite] 質問の答えだけに渡す
 */
export function markdown(source, cite) {
	return element('div', { className: 'note' }, ...blocks(parse(source), cite));
}

/** @param {import("./lib/markdown.js").Block[]} content @param {Cite} [cite] @returns {Node[]} */
export function blocks(content, cite) {
	const inline = (/** @type {string} */ text) => inlineNodes(text, cite);
	return content.map((block) => {
		if (block.type === 'heading') {
			return element(block.level <= 2 ? 'h3' : 'h4', {}, ...inline(block.text));
		}
		if (block.type === 'list') {
			return element('ul', {}, ...block.items.map((item) => element('li', {}, ...inline(item))));
		}
		return element('p', {}, ...inline(block.text));
	});
}

/** 太字と根拠の印を要素にする。 @param {string} text @param {Cite} [cite] */
function inlineNodes(text, cite) {
	return bolds(text).flatMap(({ text: part, isBold }) => {
		const nodes = cite
			? citations(part).map((item) => (typeof item === 'string' ? item : cite(item)))
			: [part];
		return isBold ? [element('strong', {}, ...nodes)] : nodes;
	});
}
