/** @typedef {{speaker: number | undefined, segmentId: number, start: number, length: number}} Turn 続けて話した1人分。`start` は講演の初めからの秒 */

/**
 * 話した人が替わる所で区切る。次の人が話し始めるまでを、1人分の長さにする。
 * @param {Pick<import("../api.js").Talk, "start" | "seconds">} talk
 * @param {Pick<import("../api.js").Segment, "id" | "text" | "position" | "seconds" | "speaker">[]} segments
 * @returns {Turn[]}
 */
export function turns(talk, segments) {
	const spoken = segments.filter(({ text }) => text);
	const heads = spoken.filter(
		(segment, index) => index === 0 || spoken[index - 1].speaker !== segment.speaker,
	);
	const last = spoken.at(-1);
	const end = Math.max(talk.seconds ?? 0, last ? last.position + last.seconds - talk.start : 0);
	const starts = heads.map((head, index) =>
		index === 0 ? 0 : Math.max(0, head.position - talk.start),
	);
	return heads.map((head, index) => ({
		speaker: head.speaker,
		segmentId: head.id,
		start: starts[index],
		length: (starts[index + 1] ?? end) - starts[index],
	}));
}

/** @param {number} seconds */
export const minutes = (seconds) => `${Math.round(seconds / 60)}分`;

/** 話した長さ。短い発言が「0分」にならないよう、1分未満は秒で出す。 @param {number} seconds */
export function spokenLength(seconds) {
	const rounded = Math.round(seconds);
	return rounded < 60 ? `${rounded}秒` : minutes(rounded);
}
