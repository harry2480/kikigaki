import { normalize, occurrences, phrases, places } from './doubts.js';

/** @typedef {import("../api.js").Segment} Segment */
/** 語句が出てくる1か所。`at` は文の何文字目か。 @typedef {{key: string, segment: Segment, at: number}} Match */

/** 語句が出てくる所を、読む順に並べる。 @param {Segment[]} segments @param {string} phrase @returns {Match[]} */
export function matches(segments, phrase) {
	return segments.flatMap((segment) =>
		occurrences(segment.text ?? '', phrase).map((at) => ({
			key: `${segment.id}:${at}`,
			segment,
			at,
		})),
	);
}

/**
 * 聞き取りが怪しい語句と、出てくる数。読む順に並べる。
 * @param {Segment[]} segments
 */
export function wrongs(segments) {
	return phrases(places(segments)).map(({ doubt }) => ({
		phrase: doubt.phrase,
		candidates: doubt.candidates,
		reason: doubt.reason,
		count: matches(segments, doubt.phrase).length,
	}));
}

/**
 * 選んだ所だけを置き換えた文。1つの文に何か所あっても、文は1つにまとめる。
 * @param {Match[]} chosen `matches` が返した順 @param {string} phrase @param {string} value
 * @returns {{before: Segment, text: string}[]}
 */
export function replaced(chosen, phrase, value) {
	/** @type {Map<number, {before: Segment, text: string, from: number}>} */
	const changes = new Map();
	for (const { segment, at } of chosen) {
		const change = changes.get(segment.id) ?? { before: segment, text: '', from: 0 };
		change.text += (segment.text ?? '').slice(change.from, at) + value;
		change.from = at + phrase.length;
		changes.set(segment.id, change);
	}
	return [...changes.values()].map(({ before, text, from }) => ({
		before,
		text: normalize(text + (before.text ?? '').slice(from)),
	}));
}

/** 一覧で見分けられるように、前後を少し付ける。 @param {string} text @param {number} at @param {number} length */
export function excerpt(text, at, length) {
	const around = 24;
	const start = Math.max(0, at - around);
	const end = at + length + around;
	return {
		before: (start > 0 ? '…' : '') + text.slice(start, at),
		after: text.slice(at + length, end) + (end < text.length ? '…' : ''),
	};
}
