import { element } from './dom.js';
import { isNone, items, sections } from './lib/note.js';
import { blocks } from './markdown-view.js';

/**
 * 講演ノート。要点から順に出し、長い本文は畳んでおく。
 * @param {string} source @param {{isSummary?: boolean}} [options] 要点とキーワードだけにするか
 */
export function noteView(source, { isSummary = false } = {}) {
	// 短い項目を先に、畳んだ長い本文を最後に出す
	const all = sections(source).sort((a, b) => Number(isLong(a.title)) - Number(isLong(b.title)));
	const shown = isSummary ? all.filter(({ title }) => ['要点', 'キーワード'].includes(title)) : all;
	return element(
		'div',
		{ className: 'note' },
		...shown.flatMap(({ title, blocks: content }) => {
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
			return [element('h3', {}, title), ...body(title, content)];
		}),
	);
}

/** @param {string} title */
const isLong = (title) => title.startsWith('日本語訳') || title.startsWith('原文');

/** @param {string} title @param {import("./lib/markdown.js").Block[]} content @returns {Node[]} */
function body(title, content) {
	if (isNone(content)) return [element('p', { className: 'muted' }, 'なし')];
	const texts = items(content);
	if (title === 'キーワード' || title === '製品と技術の名前') {
		return [element('ul', { className: 'words' }, ...texts.map((text) => element('li', {}, text)))];
	}
	const paragraphs = texts.map((text) => element('p', {}, text));
	return title === '聞き取りが怪しい所'
		? [element('div', { className: 'doubt' }, ...paragraphs)]
		: paragraphs;
}
