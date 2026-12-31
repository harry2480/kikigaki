import { canTellSpeakers } from './host.js';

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
			if (!canTellSpeakers()) return '';
			return '話者を見分けられませんでした。「話者を付ける」でやり直せます。';
		default:
			return '';
	}
}
