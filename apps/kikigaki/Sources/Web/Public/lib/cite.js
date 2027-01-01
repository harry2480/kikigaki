/** 答えに添えた根拠の1つ。`id` は文の番号。番号を付ける前の答えには無い。 @typedef {{time: string, id?: number}} Citation */

const one = String.raw`\d{1,2}:\d{2}(?:\s*#\d+)?`;
const between = String.raw`\s*[,、~〜–-]\s*`;
const group = new RegExp(String.raw`\[(${one}(?:${between}${one})*)\]`);

/**
 * 「[10:05 #123]」のような根拠の印と、ほかの文字に分ける。
 * @param {string} text @returns {(string | Citation)[]}
 */
export function citations(text) {
	return text.split(group).flatMap((part, index) => {
		if (index % 2 === 0) return part === '' ? [] : [part];
		return [...part.matchAll(/(\d{1,2}:\d{2})(?:\s*#(\d+))?/g)].map(([, time, id]) =>
			id === undefined ? { time } : { time, id: Number(id) },
		);
	});
}

/** 書きかけの答えから、まだ閉じていない印を除く。 @param {string} text */
export function withoutOpenCitation(text) {
	return text.replace(/\[[\d:#,、~〜–\s-]*$/, '');
}

/** コピーする答え。根拠の印から、このアプリでしか使わない文の番号を除く。 @param {string} text */
export function withoutCitationIds(text) {
	return text
		.split(group)
		.map((part, index) => (index % 2 === 0 ? part : `[${part.replace(/\s*#\d+/g, '')}]`))
		.join('');
}

/** 発言へのリンク。 @param {number} talkId @param {number} segmentId */
export const segmentHash = (talkId, segmentId) => `#/talks/${talkId}/segments/${segmentId}`;

/** 講演のタブと、URLでの名前。 */
const TAB_NAMES = {
	note: 'note',
	translation: 'translation',
	original: 'transcript',
	question: 'questions',
};

/** @typedef {keyof typeof TAB_NAMES} Tab */

/** タブへのリンク。 @param {number} talkId @param {Tab} tab */
export const tabHash = (talkId, tab) => `#/talks/${talkId}/${TAB_NAMES[tab]}`;

/** URLで選んでいる講演と、その中の発言かタブ。 @typedef {{talkId?: number, segmentId?: number, tab?: Tab}} TalkPath */

/** 講演の画面でなければnull。 @param {string} path 「#/」を除いたもの @returns {TalkPath | null} */
export function talkPath(path) {
	const match = /^talks(?:\/(\d+)(?:\/segments\/(\d+)|\/([a-z]+))?)?$/.exec(path);
	if (!match) return null;
	const [, talkId, segmentId, name] = match;
	const tab = /** @type {Tab[]} */ (Object.keys(TAB_NAMES)).find((id) => TAB_NAMES[id] === name);
	if (name !== undefined && !tab) return null;
	return {
		talkId: talkId === undefined ? undefined : Number(talkId),
		segmentId: segmentId === undefined ? undefined : Number(segmentId),
		tab,
	};
}
