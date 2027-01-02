import { element } from './dom.js';
import { isPlain, rich } from './lib/rich.js';

const TAGS = { bold: 'strong', italic: 'em', strike: 's', code: 'code' };

/**
 * 直した文のMarkdownを要素にする。記号の無い文なら空を返す。
 * @param {string} source
 * @param {(text: string, at: number) => (Node | string)[]} [fill] 文字に印を付けるとき、`at` は生の文の何文字目か
 * @returns {HTMLElement[]}
 */
export function richNodes(source, fill = (text) => [text]) {
	const blocks = rich(source);
	if (isPlain(blocks)) return [];
	const row = (/** @type {import("./lib/rich.js").Row} */ { pieces }) =>
		pieces.map(({ text, at, styles, href }) => {
			/** @type {HTMLElement} */
			let node = element('span', {}, ...fill(text, at));
			node.dataset.at = String(at);
			for (const style of styles.toReversed()) node = element(TAGS[style], {}, node);
			if (!href) return node;
			const link = element('a', { href, target: '_blank', rel: 'noopener noreferrer' }, node);
			// リンクを押したときは、文を直し始めない
			link.addEventListener('click', (event) => event.stopPropagation());
			return link;
		});
	return blocks.map(({ type, level, rows }) => {
		if (type === 'bullets' || type === 'numbers') {
			const items = rows.map((item) => {
				const node = element('li', {}, ...row(item));
				if (item.number !== undefined) node.setAttribute('value', String(item.number));
				if (item.isDone !== undefined) {
					node.className = 'task';
					// 印を見せるだけ。付け外しは、生の文の [ ] と [x] で行う
					const label = item.isDone ? '済み' : '未完了';
					node.prepend(
						element('input', {
							type: 'checkbox',
							checked: item.isDone,
							disabled: true,
							'aria-label': label,
						}),
					);
				}
				if (item.depth > 0) node.style.marginLeft = `${item.depth * 1.2}em`;
				return node;
			});
			return element(type === 'numbers' ? 'ol' : 'ul', {}, ...items);
		}
		const lines = rows.flatMap((line, index) => [
			...(index > 0 ? [type === 'code' ? '\n' : element('br')] : []),
			...row(line),
		]);
		if (type === 'heading') {
			const heading = element('p', { className: `heading ${level <= 2 ? 'large' : ''}` }, ...lines);
			heading.setAttribute('role', 'heading');
			heading.setAttribute('aria-level', String(Math.min(6, level + 2)));
			return heading;
		}
		if (type === 'code') return element('pre', {}, element('code', {}, ...lines));
		return element(type === 'quote' ? 'blockquote' : 'p', {}, ...lines);
	});
}

/** 表示の中の位置が、生の文の何文字目か。 @param {HTMLElement} sentence @param {Node} node @param {number} offset */
export function sourceOffset(sentence, node, offset) {
	const point = document.createRange();
	point.setStart(node, offset);
	point.collapse(true);
	/** @type {HTMLElement[]} */
	const pieces = [...sentence.querySelectorAll('[data-at]')].filter(
		(piece) => piece instanceof HTMLElement,
	);
	const length = (/** @type {Node} */ from) => {
		const range = document.createRange();
		range.setStart(from, 0);
		range.setEnd(node, offset);
		return range.toString().length;
	};
	if (pieces.length === 0) return length(sentence);
	// 記号の上や行の間なら、次の文字の初めとみなす
	const piece = pieces.find((item) => point.comparePoint(item, item.childNodes.length) >= 0);
	const last = pieces[pieces.length - 1];
	if (!piece) return Number(last.dataset.at) + (last.textContent ?? '').length;
	return Number(piece.dataset.at) + (piece.contains(node) ? length(piece) : 0);
}
