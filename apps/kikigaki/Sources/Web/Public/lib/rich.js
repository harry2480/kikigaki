/**
 * 本人が直した文のMarkdownを読む。生の文の何文字目かを持ち、押した所から続きを直せるようにする。
 * HTMLは文字のまま扱う。
 * @typedef {"bold" | "italic" | "strike" | "code"} Style
 * @typedef {{text: string, at: number, styles: Style[], href?: string}} Piece
 * @typedef {{pieces: Piece[], depth: number, number?: number, isDone?: boolean}} Row `isDone` は、チェックリストの行にだけある
 * @typedef {{type: "heading" | "bullets" | "numbers" | "quote" | "code" | "paragraph", level: number, rows: Row[]}} Block
 */

const INLINE =
	/(`+)(.+?)\1|\*\*(.+?)\*\*|~~(.+?)~~|\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)|(?<![0-9A-Za-z*])\*([^\s*,.)](?:[^*]*[^\s*(])?)\*(?![0-9A-Za-z*])/g;

/** @param {string} text @param {number} at @param {Style[]} [styles] @param {string} [href] @returns {Piece[]} */
function inline(text, at, styles = [], href) {
	/** @type {Piece[]} */
	const pieces = [];
	let from = 0;
	const plain = (/** @type {number} */ to) => {
		if (to > from) pieces.push({ text: text.slice(from, to), at: at + from, styles, href });
	};
	for (const match of text.matchAll(INLINE)) {
		const [all, ticks, code, bold, strike, label, url, italic] = match;
		plain(match.index);
		const start = at + match.index;
		from = match.index + all.length;
		if (code) {
			pieces.push({ text: code, at: start + ticks.length, styles: [...styles, 'code'], href });
		} else if (bold) pieces.push(...inline(bold, start + 2, [...styles, 'bold'], href));
		else if (strike) pieces.push(...inline(strike, start + 2, [...styles, 'strike'], href));
		else if (label) pieces.push(...inline(label, start + 1, styles, url));
		else pieces.push(...inline(italic, start + 1, [...styles, 'italic'], href));
	}
	plain(text.length);
	return pieces;
}

/** @param {string} source @returns {Block[]} */
export function rich(source) {
	/** @type {Block[]} */
	const blocks = [];
	let at = 0;
	let isOpen = false;
	let isCode = false;
	/** @param {Block["type"]} type @param {Row} row @param {number} [level] */
	const add = (type, row, level = 0) => {
		const last = blocks.at(-1);
		if (isOpen && last?.type === type && type !== 'heading') last.rows.push(row);
		else blocks.push({ type, level, rows: [row] });
		isOpen = true;
	};
	for (const line of source.split('\n')) {
		const start = at;
		at += line.length + 1;
		if (/^\s*```/.test(line)) {
			isCode = !isCode;
			isOpen = false;
			continue;
		}
		if (isCode) {
			add('code', { pieces: [{ text: line, at: start, styles: [] }], depth: 0 });
			continue;
		}
		if (line.trim() === '') {
			isOpen = false;
			continue;
		}
		const [, space, mark, text] =
			/^(\s*)(#{1,6}\s+|[-*+]\s+|\d{1,3}[.)]\s+|>\s?)(.*)$/.exec(line) ?? [];
		if (!mark || text === '') {
			add('paragraph', { pieces: inline(line, start), depth: 0 });
			continue;
		}
		const head = space.length + mark.length;
		const task = /^[-*+]/.test(mark) ? /^\[([ xX])\]\s+(?=\S)/.exec(text) : null;
		const skip = task?.[0].length ?? 0;
		const pieces = inline(text.slice(skip), start + head + skip);
		const depth = Math.min(3, Math.floor(space.replaceAll('\t', '  ').length / 2));
		if (mark[0] === '#') add('heading', { pieces, depth: 0 }, mark.trim().length);
		else if (mark[0] === '>') add('quote', { pieces, depth: 0 });
		else if (/\d/.test(mark)) add('numbers', { pieces, depth, number: Number.parseInt(mark, 10) });
		else if (task) add('bullets', { pieces, depth, isDone: task[1] !== ' ' });
		else add('bullets', { pieces, depth });
	}
	return blocks;
}

/** 記号も改行も無い、ただの文か。 @param {Block[]} blocks */
export function isPlain(blocks) {
	if (blocks.length !== 1 || blocks[0].type !== 'paragraph' || blocks[0].rows.length !== 1) {
		return false;
	}
	const { pieces } = blocks[0].rows[0];
	return pieces.length === 1 && pieces[0].styles.length === 0 && !pieces[0].href;
}
