import { day } from './format.js';

/** 前に取り込んだか、録音した音。 @typedef {{name: string, addedAt?: string, talkId?: number}} Known */

/** 取り込み済みの音だと知らせる文。 @param {Known} known */
export function knownText({ name, addedAt, talkId }) {
	const notes = [
		addedAt === undefined ? '' : `${day(new Date(addedAt))}に取り込み済み`,
		talkId === undefined ? '講演は削除済み' : '',
	].filter((text) => text !== '');
	return `「${name}」と同じ音声です${notes.length > 0 ? `（${notes.join('、')}）` : ''}`;
}

/**
 * 裏で進める取り込みの、進み具合のほかに伝える文。
 * @param {{title: string, talkId?: number, problem?: string}} item
 */
export function resultText({ title, talkId, problem }) {
	if (problem !== undefined) return `「${title}」を取り込めませんでした。${problem}`;
	return talkId === undefined
		? '前に終わらなかったので、続きから進めています'
		: `「${title}」を取り込みました`;
}

/** 取り込むファイルの名前から決める講演名。 @param {string} fileName */
export function talkName(fileName) {
	return fileName
		.replace(/(?<=.)\.[^.\s]{1,5}$/, '')
		.trim()
		.slice(0, 200);
}

/** 名前の順。「2」を「10」より前にする。 @template {{name: string}} T @param {T[]} files @returns {T[]} */
export function byName(files) {
	return [...files].sort((a, b) => a.name.localeCompare(b.name, 'ja', { numeric: true }));
}

/** 1つを別の位置に移した並び。 @template T @param {T[]} items @param {number} from @param {number} to @returns {T[]} */
export function moved(items, from, to) {
	const result = [...items];
	result.splice(to, 0, ...result.splice(from, 1));
	return result;
}

/** @param {number} bytes */
export function fileSize(bytes) {
	return bytes < 1e6
		? `${Math.max(1, Math.round(bytes / 1e3))}KB`
		: bytes < 1e9
			? `${Math.round(bytes / 1e6)}MB`
			: `${(bytes / 1e9).toFixed(1)}GB`;
}
