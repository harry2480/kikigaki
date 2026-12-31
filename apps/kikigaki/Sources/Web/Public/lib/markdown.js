/**
 * ノートで使う見出し、箇条書き、段落だけを読む。HTMLは文字のまま扱う。
 * @typedef {{type: "heading", level: number, text: string}
 *   | {type: "list", items: string[]}
 *   | {type: "paragraph", text: string}} Block
 */

/** @param {string} source @returns {Block[]} */
export function parse(source) {
	/** @type {Block[]} */
	const blocks = [];
	let isOpen = false;
	for (const line of source.split('\n')) {
		const heading = /^(#{1,6})\s+(.*)$/.exec(line);
		const item = /^\s*[-*]\s+(.*)$/.exec(line);
		const last = isOpen ? blocks[blocks.length - 1] : undefined;
		if (line.trim() === '') {
			isOpen = false;
		} else if (heading) {
			blocks.push({ type: 'heading', level: heading[1].length, text: heading[2] });
			isOpen = false;
		} else if (item) {
			if (last?.type === 'list') last.items.push(item[1]);
			else blocks.push({ type: 'list', items: [item[1]] });
			isOpen = true;
		} else if (last?.type === 'paragraph') {
			last.text += `\n${line}`;
		} else if (last?.type === 'list') {
			last.items[last.items.length - 1] += `\n${line.trim()}`;
		} else {
			blocks.push({ type: 'paragraph', text: line });
			isOpen = true;
		}
	}
	return blocks;
}

/** 「**」で挟んだ太字と、ほかの文字に分ける。 @param {string} text */
export function bolds(text) {
	return text
		.split(/\*\*(.+?)\*\*/)
		.map((part, index) => ({ text: part, isBold: index % 2 === 1 }))
		.filter((part) => part.text !== '');
}
