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

/** @param {string | Date} date @returns {string} 例: 2027年1月15日 */
function day(date) {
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

/** 音の大きさ(dBFS)を、0から100の棒の長さにする。 @param {number} level */
export function meterValue(level) {
	return Math.round(Math.min(100, Math.max(0, ((level + 60) / 60) * 100)));
}
