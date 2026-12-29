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

/** 箇条書きの項目と段落を、1つずつの文にする。 @param {Block[]} blocks */
export function items(blocks) {
	return blocks.flatMap((block) => (block.type === 'list' ? block.items : [block.text]));
}

/** 中身が「なし」だけか。 @param {Block[]} blocks */
export function isNone(blocks) {
	return items(blocks).every((item) => /^なし。?$/.test(item.trim()));
}
