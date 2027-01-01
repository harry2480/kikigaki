import { element } from './dom.js';
import { FAQ, isNone, items, sections } from './lib/note.js';
import { blocks } from './markdown-view.js';

export const DOUBTS = '聞き取りが怪しい所';

/**
 * 講演ノート。要約から順に出し、長い本文は畳んでおく。
 * @param {string} source @param {Node} [doubts] 「聞き取りが怪しい所」に、ノートの文章の代わりに出すもの
 */
export function noteView(source, doubts) {
	// 短い項目を先に、畳んだ長い本文を最後に出す
	const all = sections(source)
		.filter(({ title }) => title !== FAQ)
		.sort((a, b) => Number(isLong(a.title)) - Number(isLong(b.title)));
	return element(
		'div',
		{ className: 'note' },
		...all.flatMap(({ title, blocks: content }) => {
			if (content.length === 0) return [];
			if (isLong(title)) {
				return [
					element(
						'details',
						{},
						element(
							'summary',
							{},
							title.startsWith('原文') ? '整えた原文を読む' : '整えた日本語の本文を読む',
						),
						...blocks(content),
					),
				];
			}
			const inside = title === DOUBTS && doubts ? [doubts] : body(title, content);
			return [element('h3', {}, title), ...inside];
		}),
	);
}

/** @param {string} title */
const isLong = (title) => title.startsWith('日本語訳') || title.startsWith('原文');

/** @param {string} title @param {import("./lib/markdown.js").Block[]} content @returns {Node[]} */
function body(title, content) {
	if (isNone(content)) return [element('p', { className: 'muted' }, 'なし')];
	if (title === 'まとめ') return blocks(content);
	const texts = items(content);
	if (title === 'キーワード' || title === '製品と技術の名前') {
		return [element('ul', { className: 'words' }, ...texts.map((text) => element('li', {}, text)))];
	}
	const paragraphs = texts.map((text) => element('p', {}, text));
	return title === DOUBTS ? [element('div', { className: 'doubt' }, ...paragraphs)] : paragraphs;
}
