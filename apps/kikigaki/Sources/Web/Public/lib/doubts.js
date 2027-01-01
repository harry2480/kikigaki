/** @typedef {import("../api.js").Segment} Segment */
/** @typedef {import("../api.js").Doubt} Doubt */
/** まだ確かめていない所。 @typedef {{segment: Segment, doubt: Doubt}} Place */

/** 保存される文の形。改行は残す。サーバーの TranscriptEdit.normalize と同じ。 @param {string} text */
export function normalize(text) {
	return text
		.replace(/\r\n|[\r\u0085\u2028\u2029]/g, '\n')
		.replace(/[^\S\n]+$/gm, '')
		.replace(/\n{3,}/g, '\n\n')
		.trim();
}

/** 置き換える語句の形。1行にする。 @param {string} text */
export function singleLine(text) {
	return text
		.split(/[\n\r\u0085\u2028\u2029]/)
		.map((line) => line.trim())
		.filter(Boolean)
		.join(' ');
}

const isWord = (/** @type {string | undefined} */ letter) => /^[0-9A-Za-z]$/.test(letter ?? '');

/**
 * 語句が出てくる位置。「Zstandard」の中の「standard」のような、英数字の語の一部は数えない。
 * @param {string} text @param {string} phrase
 */
export function occurrences(text, phrase) {
	/** @type {number[]} */
	const starts = [];
	if (phrase === '') return starts;
	let at = text.indexOf(phrase);
	while (at >= 0) {
		const end = at + phrase.length;
		const isPart =
			(isWord(phrase[0]) && isWord(text[at - 1])) || (isWord(phrase.at(-1)) && isWord(text[end]));
		if (!isPart) starts.push(at);
		at = text.indexOf(phrase, isPart ? at + 1 : end);
	}
	return starts;
}

/** @param {string} text @param {string} phrase @param {string} value */
export function replacePhrase(text, phrase, value) {
	let result = '';
	let from = 0;
	for (const at of occurrences(text, phrase)) {
		result += text.slice(from, at) + value;
		from = at + phrase.length;
	}
	return result + text.slice(from);
}

/** 文の中に、まだ残っていて確かめていないもの。 @param {Segment} segment */
function remaining(segment) {
	const text = segment.text ?? '';
	return segment.doubts.filter(
		(doubt) => !doubt.isChecked && occurrences(text, doubt.phrase).length > 0,
	);
}

/**
 * 文を、印を付ける語句とそれ以外に分ける。重なる語句は、先に始まる長い方だけに印を付ける。
 * @param {Segment} segment @returns {{text: string, doubt: Doubt | null}[]}
 */
export function marks(segment) {
	const text = segment.text ?? '';
	const found = remaining(segment)
		.flatMap((doubt) => occurrences(text, doubt.phrase).map((at) => ({ at, doubt })))
		.sort((a, b) => a.at - b.at || b.doubt.phrase.length - a.doubt.phrase.length);
	/** @type {{text: string, doubt: Doubt | null}[]} */
	const parts = [];
	let from = 0;
	for (const { at, doubt } of found) {
		if (at < from) continue;
		if (at > from) parts.push({ text: text.slice(from, at), doubt: null });
		from = at + doubt.phrase.length;
		parts.push({ text: text.slice(at, from), doubt });
	}
	if (from < text.length) parts.push({ text: text.slice(from), doubt: null });
	return parts;
}

/** まだ確かめていない所を、読む順に並べる。 @param {Segment[]} segments @returns {Place[]} */
export function places(segments) {
	return segments.flatMap((segment) => {
		const text = segment.text ?? '';
		return remaining(segment)
			.map((doubt) => ({ segment, doubt, at: occurrences(text, doubt.phrase)[0] }))
			.sort((a, b) => a.at - b.at)
			.map(({ doubt }) => ({ segment, doubt }));
	});
}

/** 語句ごとの、最初の所。同じ語句は1件と数える。 @param {Place[]} list */
export function phrases(list) {
	const seen = new Set();
	return list.filter(({ doubt }) => !seen.has(doubt.phrase) && seen.add(doubt.phrase));
}

/** 次の別の語句。最後まで行ったら初めに戻る。 @param {Place[]} list @param {string} phrase */
export function nextPhrase(list, phrase) {
	const order = phrases(list);
	const index = order.findIndex(({ doubt }) => doubt.phrase === phrase);
	return order[(index + 1) % order.length];
}

/** 直した所の次。後ろに無ければ初めに戻る。 @param {Place[]} list @param {number} position */
export function placeFrom(list, position) {
	return list.find(({ segment }) => segment.position >= position) ?? list[0];
}
