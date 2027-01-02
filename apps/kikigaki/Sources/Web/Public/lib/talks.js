import { dateTime, dayWithWeekday } from './format.js';
import { host } from './host.js';

/** @typedef {import("../api.js").Talk} Talk */

/** ノートの状態の言葉と色。 @param {Talk} talk @returns {{label: string, tone: "sub" | "warn" | "bad"}} */
export function noteStatus(talk) {
	switch (talk.divisionStatus) {
		case 'pending':
		case 'processing':
			return { label: '講演の区切り探し待ち', tone: 'warn' };
		case 'done':
			return { label: '分け方の確認待ち', tone: 'warn' };
		case 'failed':
			return { label: '講演の区切りを探せません', tone: 'bad' };
		case 'applied':
			return { label: '分ける前の録音', tone: 'sub' };
	}
	switch (talk.noteStatus) {
		case 'done':
			return { label: 'ノート完了', tone: 'sub' };
		case 'processing':
			return { label: '作成中', tone: 'warn' };
		case 'pending':
			return { label: '順番待ち', tone: 'warn' };
		case 'failed':
			return { label: '失敗', tone: 'bad' };
		default:
			return { label: '録音中', tone: 'bad' };
	}
}

/** ノートが読めないときの説明。 @param {Talk} talk */
export function noteMessage(talk) {
	if (talk.divisionStatus === 'applied') return 'ノートは、分けた講演ごとに作ります。';
	if (talk.divisionStatus !== undefined && talk.noteStatus === 'pending') {
		return '分け方が決まると、ノートを作ります。';
	}
	switch (talk.noteStatus) {
		case 'processing':
			return 'ノートを作成中です。';
		case 'pending':
			return '順番が来るとノートを作ります。';
		case 'failed':
			return 'ノートの作成に失敗しました。原文は残っています。';
		case 'done':
			return 'ノートのファイルを読めません。';
		default:
			return '講演が終わるとノートを作ります。';
	}
}

/** 並びを変えずに、日付ごとに分ける。 @param {Talk[]} talks @returns {{day: string, talks: Talk[]}[]} */
export function byDay(talks) {
	/** @type {{day: string, talks: Talk[]}[]} */
	const groups = [];
	for (const talk of talks) {
		const day = dayWithWeekday(talk.startedAt);
		const last = groups[groups.length - 1];
		if (last?.day === day) last.talks.push(talk);
		else groups.push({ day, talks: [talk] });
	}
	return groups;
}

/**
 * 分けた講演を、分ける前の録音の下にまとめる。録音が消えていれば、ほかの講演と同じに並べる。
 * @param {Talk[]} talks @returns {{tops: Talk[], parts: Map<number, Talk[]>}} `parts` は録音の番号ごとの、始まりの順の講演
 */
export function groupParts(talks) {
	const ids = new Set(talks.map(({ id }) => id));
	/** @type {Talk[]} */
	const tops = [];
	/** @type {Map<number, Talk[]>} */
	const parts = new Map();
	for (const talk of talks) {
		if (talk.originId === undefined || !ids.has(talk.originId)) tops.push(talk);
		else parts.set(talk.originId, [...(parts.get(talk.originId) ?? []), talk]);
	}
	for (const group of parts.values()) group.sort((a, b) => a.start - b.start || a.id - b.id);
	return { tops, parts };
}

/**
 * 講演名、日時、言語に、空白で区切った語をすべて含む講演。全角と半角、大文字と小文字は区別しない。
 * @param {Talk[]} talks @param {string} query @returns {Talk[]}
 */
export function searchTalks(talks, query) {
	/** @param {string} text */
	const fold = (text) => text.normalize('NFKC').toLowerCase();
	const words = fold(query).split(/\s+/).filter(Boolean);
	return talks.filter((talk) => {
		const text = fold(`${talk.displayName} ${dateTime(talk.startedAt)} ${talk.languageLabel}`);
		return words.every((word) => text.includes(word));
	});
}

/** 消す前の確認の文。 @param {Talk[]} talks */
export function deleteMessage(talks) {
	const title =
		talks.length === 1
			? `「${talks[0].displayName}」を削除しますか`
			: `${talks.length}件の講演を削除しますか`;
	const isWorking = talks.some((talk) =>
		[talk.noteStatus, talk.speakerStatus, talk.doubtStatus, talk.divisionStatus].some(
			(status) => status === 'pending' || status === 'processing',
		),
	);
	return {
		title,
		message: `${isWorking ? '終わっていないノート作成などの処理は、途中でやめます。' : ''}文字起こし、日本語訳、質問、話者の名前は元に戻せません。音声、ノート、写真のファイルは${host.name}のゴミ箱に入ります。同じ録音の講演がほかに残っている間、音声は消しません。`,
	};
}
