import { parse } from './markdown.js';

/** @typedef {import("./markdown.js").Block} Block */

/**
 * ノートを「## 見出し」ごとに分ける。題と日時の行は、画面の見出しと重なるので除く。
 * @param {string} source @returns {{title: string, blocks: Block[]}[]}
 */
export function sections(source) {
	/** @type {{title: string, blocks: Block[]}[]} */
	const result = [];
	for (const block of parse(source)) {
		if (block.type === 'heading' && block.level === 2) {
			result.push({ title: block.text, blocks: [] });
		} else {
			result[result.length - 1]?.blocks.push(block);
		}
	}
	return result;
}

/** 質問の画面に例として出す項目。ノートには出さない。 */
export const FAQ = 'よくある質問';

/** まだ質問していない講演で、初めに出す質問の例。3つまで。 @param {string} source */
export function starterQuestions(source) {
	const section = sections(source).find(({ title }) => title === FAQ);
	if (!section || isNone(section.blocks)) return [];
	return items(section.blocks)
		.map((item) => item.trim())
		.filter((item) => item !== '' && item.length <= 60)
		.slice(0, 3);
}

/** 箇条書きの項目と段落を、1つずつの文にする。 @param {Block[]} blocks */
export function items(blocks) {
	return blocks.flatMap((block) => (block.type === 'list' ? block.items : [block.text]));
}

/**
 * ノートに書かれた怪しい所のうち、まだ直していないもの。
 * 語句が、機械の文にはあって今の文に無ければ、直したとみなす。語句を読み取れない項目は残す。
 * @param {string[]} texts @param {import("../api.js").Segment[]} segments
 */
export function leftDoubts(texts, segments) {
	return texts.filter((text) => {
		const phrase = /^(?:\[[^\]]*\]\s*)?[「『"]?(.+?)[」』"]?\s*[:：]/.exec(text)?.[1];
		if (!phrase) return true;
		const has = (/** @type {string | undefined} */ line) => line?.includes(phrase) === true;
		return (
			segments.some((segment) => has(segment.text)) ||
			!segments.some((segment) => has(segment.original))
		);
	});
}

/** 中身が「なし」だけか。 @param {Block[]} blocks */
export function isNone(blocks) {
	return items(blocks).every((item) => /^なし。?$/.test(item.trim()));
}
