/**
 * 直している文に、Markdownの記号を付ける、または外す規則。画面には触らない。
 * @typedef {"bold" | "italic" | "strike" | "code"} PairMark
 * @typedef {"heading" | "bullets" | "numbers" | "tasks" | "quote"} LineMark
 * @typedef {PairMark | LineMark | "link"} Mark
 */

/**
 * `from` から `to` を `text` に替え、その後で `start` から `end` を選ぶ。
 * @typedef {{from: number, to: number, text: string, start: number, end: number}} Change
 */

/** @type {Record<PairMark, string>} */
const PAIRS = { bold: '**', italic: '*', strike: '~~', code: '`' };

/** 行の初めの空白と、行の形を決める記号。 */
const LINE = /^(\s*)(#{1,6}\s+|[-*+]\s+(?:\[[ xX]\]\s+)?|\d{1,3}[.)]\s+|>\s?)?/;

/** @type {Record<LineMark, RegExp>} */
const KINDS = {
	heading: /^#/,
	bullets: /^[-*+]\s+$/,
	numbers: /^\d/,
	tasks: /^[-*+]\s+\[/,
	quote: /^>/,
};

/** @param {string} value @param {number} start @param {number} end @param {Mark} mark @returns {Change} */
export function decorate(value, start, end, mark) {
	if (mark === 'link') return link(value, start, end);
	if (mark === 'bold' || mark === 'italic' || mark === 'strike' || mark === 'code') {
		return wrap(value, start, end, PAIRS[mark]);
	}
	return lines(value, start, end, mark);
}

/** 選んだ所を記号で挟む。もう挟んであれば外す。 @param {string} value @param {number} start @param {number} end @param {string} pair @returns {Change} */
function wrap(value, start, end, pair) {
	// 記号の内側に空白があると、装飾にならない
	while (start < end && /\s/.test(value[start])) start++;
	while (end > start && /\s/.test(value[end - 1])) end--;
	const size = pair.length;
	const inner = value.slice(start, end);
	const before = value.slice(0, start);
	// 太字の ** を、斜体の * と取り違えない
	const isAround =
		before.endsWith(pair) &&
		value.startsWith(pair, end) &&
		(pair !== '*' || !before.endsWith('**') || before.endsWith('***'));
	if (isAround) {
		return {
			from: start - size,
			to: end + size,
			text: inner,
			start: start - size,
			end: end - size,
		};
	}
	return {
		from: start,
		to: end,
		text: `${pair}${inner}${pair}`,
		start: start + size,
		end: end + size,
	};
}

/** 選んだ文字をリンクにし、すぐに貼れるよう、URLの所を選ぶ。 @param {string} value @param {number} start @param {number} end @returns {Change} */
function link(value, start, end) {
	const label = value.slice(start, end) || '文字';
	const at = start + label.length + 3;
	return {
		from: start,
		to: end,
		text: `[${label}](https://)`,
		start: at,
		end: at + 'https://'.length,
	};
}

/** 選んだ行の形を変える。すべてその形なら、元に戻す。 @param {string} value @param {number} start @param {number} end @param {LineMark} kind @returns {Change} */
function lines(value, start, end, kind) {
	// lastIndexOf に-1を渡すと0とみなされ、先頭の改行を拾ってしまう
	const from = start > 0 ? value.lastIndexOf('\n', start - 1) + 1 : 0;
	const next = value.indexOf('\n', end);
	const to = next < 0 ? value.length : next;
	const old = value.slice(from, to).split('\n');
	const isOn = old.every((line) => KINDS[kind].test(LINE.exec(line)?.[2] ?? ''));
	const heads = { heading: '## ', bullets: '- ', tasks: '- [ ] ', quote: '> ' };
	const text = old
		.map((line, index) => {
			const [all, space] = LINE.exec(line) ?? ['', ''];
			const head = isOn ? '' : kind === 'numbers' ? `${index + 1}. ` : heads[kind];
			return space + head + line.slice(all.length);
		})
		.join('\n');
	if (start === end) {
		const caret = Math.max(from, start + text.length - (to - from));
		return { from, to, text, start: caret, end: caret };
	}
	return { from, to, text, start: from, end: from + text.length };
}

/**
 * 箇条書きの中で改行したとき、次の行の記号を続ける。中身の無い行で改行したら、箇条書きを終える。
 * @param {string} value 改行した後の文 @param {number} caret @returns {Change | null}
 */
export function continued(value, caret) {
	const end = caret - 1;
	const from = end > 0 ? value.lastIndexOf('\n', end - 1) + 1 : 0;
	const match = /^(\s*)([-*+]|\d{1,3}[.)])(\s+)(\[[ xX]\]\s+)?(.*)$/.exec(value.slice(from, end));
	if (!match) return null;
	const [, space, mark, gap, task, body] = match;
	if (body === '') return { from, to: caret, text: '', start: from, end: from };
	const number = /^\d+/.exec(mark)?.[0];
	const head =
		space +
		(number ? `${Number(number) + 1}${mark.slice(number.length)}` : mark) +
		gap +
		(task ? '[ ] ' : '');
	const at = caret + head.length;
	return { from: caret, to: caret, text: head, start: at, end: at };
}
