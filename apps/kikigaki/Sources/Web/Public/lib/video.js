import { duration } from './format.js';

/** 配信に追いつくまでの様子を伝える文。 @param {number | undefined} behind 残りの音の秒数 */
export function behindText(behind) {
	if (behind === undefined) return '';
	const minutes = Math.ceil(behind / 60);
	return `配信の最初から受け取り中（残り約${minutes}分ぶん）`;
}

/**
 * yt-dlpの版か、更新の結果を伝える文。
 * @param {{version?: string, problem?: string}} tool @param {string} [before] 更新する前の版
 */
export function toolText({ version, problem }, before) {
	if (problem !== undefined) return problem;
	if (version === undefined) return 'yt-dlpが入っていません。入れると使えます';
	if (before === undefined) {
		return `yt-dlp ${version}。開けるはずの動画が開けないときは、更新してください`;
	}
	return before === version
		? `yt-dlpは、すでに最新です（${version}）`
		: `yt-dlpを${version}に更新しました`;
}

/** @typedef {{title: string, state: "upcoming" | "live" | "finished", seconds: number | undefined, known?: import("./imports.js").Known}} VideoInfo */

/** URLの欄の下に出す、動画の中身。 @param {VideoInfo} info */
export function infoText({ title, state, seconds }) {
	if (state === 'upcoming') return `${title}（まだ始まっていない配信です）`;
	if (state === 'live') return `${title}（配信中）`;
	return seconds === undefined ? title : `${title}（${duration(seconds)}）`;
}
