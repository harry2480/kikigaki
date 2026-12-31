import { dayWithWeekday } from './format.js';

/** @typedef {import("../api.js").Talk} Talk */

/** ノートの状態の言葉と色。 @param {Talk} talk @returns {{label: string, tone: "sub" | "warn" | "bad"}} */
export function noteStatus(talk) {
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

/** この講演のノートの進み具合。作っていなければnull。 @param {Talk} talk @param {import("../api.js").Live} live */
export function noteProgress(talk, live) {
	const progress = live.noteProgress;
	return talk.noteStatus === 'processing' && progress?.talkId === talk.id ? progress : null;
}

/** ノートが読めないときの説明。 @param {Talk} talk */
export function noteMessage(talk) {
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

/** 消す前の確認の文。 @param {Talk[]} talks */
export function deleteMessage(talks) {
	const title =
		talks.length === 1
			? `「${talks[0].displayName}」を削除しますか`
			: `${talks.length}件の講演を削除しますか`;
	return {
		title,
		message:
			'文字起こし、日本語訳、質問、話者の名前は元に戻せません。音声、ノート、写真のファイルはMacのゴミ箱に入ります。同じ録音の講演がほかに残っている間、音声は消しません。',
	};
}
