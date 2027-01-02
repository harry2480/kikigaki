import { normalize } from './doubts.js';

/** @typedef {import("../api.js").Segment} Segment */

/** 分け目を1回で動かす秒数。 */
export const STEP = 0.5;
/** 分けた文の最も短い長さ(秒)。サーバーの SplitRules と同じ。 */
const SHORTEST = 0.2;

/** 文の `offset` 文字目で分けた前と後ろ。片方が空になるならnull。 @param {string} text @param {number} offset */
export function halves(text, offset) {
	const first = text.slice(0, offset);
	const second = text.slice(offset);
	return first.trim() === '' || second.trim() === '' ? null : { first, second };
}

/**
 * 書きかけの `head` までが、保存した文の何文字目か。保存すると、行の終わりの空白などが整うため。
 * @param {string} text 保存した文 @param {string} head 書きかけの、分ける所より前
 */
export function savedOffset(text, head) {
	const saved = text.startsWith(head) ? head : normalize(head);
	return Math.min(saved.length, text.length);
}

/**
 * その文字を話し始める、録音の中の位置(秒)。語ごとの時刻は無いので、文字の割合から見積もる。
 * @param {Pick<Segment, "position" | "seconds">} segment @param {number} offset @param {number} length
 */
export function splitPoint({ position, seconds }, offset, length) {
	return within(position + seconds * (offset / length), position, position + seconds);
}

/** 両方の文が残る所に収める。 @param {number} at @param {number} start @param {number} end */
export function within(at, start, end) {
	return Math.max(start + SHORTEST, Math.min(at, end - SHORTEST));
}

/** 同じ文から分けた、すぐ前の文。無ければundefined。 @param {Segment[]} segments @param {number} id */
export function previousPart(segments, id) {
	const index = segments.findIndex((segment) => segment.id === id);
	const before = segments[index - 1];
	const whole = segments[index]?.whole;
	return whole !== undefined && before?.whole === whole ? before : undefined;
}
