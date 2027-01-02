const pad = (/** @type {number} */ value) => String(value).padStart(2, '0');

/** @param {number} seconds @returns {string} 例: 01:02:03 */
export function clock(seconds) {
	const total = Math.max(0, Math.floor(seconds));
	return `${pad(Math.floor(total / 3600))}:${pad(Math.floor(total / 60) % 60)}:${pad(total % 60)}`;
}

/** @param {number | undefined} seconds */
export function duration(seconds) {
	if (seconds === undefined) return '録音中';
	const minutes = Math.round(seconds / 60);
	return minutes >= 60 ? `${Math.floor(minutes / 60)}時間${minutes % 60}分` : `${minutes}分`;
}

/** @param {string | Date} date @returns {string} 例: 09:05 */
export function time(date) {
	const value = new Date(date);
	return `${pad(value.getHours())}:${pad(value.getMinutes())}`;
}

/** @param {number} date ミリ秒 @returns {string} 例: 09:05:03.5 */
export function preciseTime(date) {
	// 四捨五入で60秒にならないよう、先に0.1秒にそろえる
	const value = new Date(Math.round(date / 100) * 100);
	return `${time(value)}:${pad(value.getSeconds())}.${Math.floor(value.getMilliseconds() / 100)}`;
}

/** @param {string | Date} date @returns {string} 例: 2027年1月15日 */
export function day(date) {
	const value = new Date(date);
	return `${value.getFullYear()}年${value.getMonth() + 1}月${value.getDate()}日`;
}

/** @param {string | Date} date @returns {string} 例: 2027年1月15日（金） */
export function dayWithWeekday(date) {
	return `${day(date)}（${'日月火水木金土'[new Date(date).getDay()]}）`;
}

/** @param {string | Date} date @returns {string} 例: 2027年1月15日 09:05 */
export function dateTime(date) {
	return `${day(date)} ${time(date)}`;
}

/**
 * 書き出す音声のファイル名。ノートのファイル名と同じ形にする。
 * @param {string | Date} startedAt @param {string} name @returns {string} 例: 2027-01-15 0905 講演名.wav
 */
export function audioFileName(startedAt, name) {
	const value = new Date(startedAt);
	const date = `${value.getFullYear()}-${pad(value.getMonth() + 1)}-${pad(value.getDate())}`;
	const characters = [...name.replace(/[/\\:*?"<>|\p{Cc}]/gu, '-').trim()];
	// ファイル名の上限は255バイト。日付と、ブラウザが付ける番号のぶんを残す
	while (new TextEncoder().encode(characters.join('')).length > 180) characters.pop();
	return `${date} ${pad(value.getHours())}${pad(value.getMinutes())} ${characters.join('')}.wav`;
}

/** 音の大きさ(dBFS)を、0から100の棒の長さにする。 @param {number} level */
export function meterValue(level) {
	return Math.round(Math.min(100, Math.max(0, ((level + 60) / 60) * 100)));
}
