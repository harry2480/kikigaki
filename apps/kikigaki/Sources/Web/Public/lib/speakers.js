/** @typedef {import("../api.js").Speaker} Speaker */
/** @typedef {import("../api.js").Segment} Segment */

/**
 * この文の前に出す話者。前の文と同じか、話者を付けていない講演ならnull。
 * @param {Speaker[]} speakers @param {Segment | undefined} before 前に出ている文 @param {Segment} segment
 * @returns {{label: string, speaker: Speaker | undefined} | null} 分からなければ `speaker` はundefined
 */
export function speakerChange(speakers, before, segment) {
	// 声ではなかった区間は隠すので、名前も出さない
	if (speakers.length === 0 || segment.text === '') return null;
	if (before && before.speaker === segment.speaker) return null;
	const speaker = speakers.find((item) => item.number === segment.speaker);
	return { label: speaker?.displayName ?? '不明', speaker };
}

/** 話者の判定の様子。伝えることが無ければ空。 @param {import("../api.js").Talk} talk */
export function speakerMessage(talk) {
	switch (talk.speakerStatus) {
		case 'pending':
		case 'processing':
			return '話者を見分けています。終わると、名前がここに付きます。';
		case 'failed':
			return '話者を見分けられませんでした。「話者を付ける」でやり直せます。';
		default:
			return '';
	}
}

/** この文から続く、同じ話者の文。 @param {Segment[]} segments 音声の順 @param {number} id */
export function speakerRun(segments, id) {
	const spoken = segments.filter(({ text }) => text);
	const from = spoken.slice(spoken.findIndex((segment) => segment.id === id));
	const end = from.findIndex(({ speaker }) => speaker !== from[0].speaker);
	return end < 0 ? from : from.slice(0, end);
}

/**
 * その名前にすると、1人にまとまる話者。サーバーと同じく、空白の違いは区別しない。
 * @param {import("../api.js").Speaker[]} speakers
 * @param {import("../api.js").Speaker} speaker 名前を変える話者 @param {string} name
 */
export function sameSpeaker(speakers, speaker, name) {
	const shown = name.trim().replace(/\s+/g, ' ') || `話者${speaker.number}`;
	return speakers.find((other) => other.number !== speaker.number && other.displayName === shown);
}
