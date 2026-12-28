/** @param {number} seconds @returns {string} 例: 1:02:03 */
export function clock(seconds) {
	const total = Math.max(0, Math.floor(seconds));
	const pad = (/** @type {number} */ value) => String(value).padStart(2, '0');
	return `${Math.floor(total / 3600)}:${pad(Math.floor(total / 60) % 60)}:${pad(total % 60)}`;
}

/** @param {number | undefined} seconds */
export function duration(seconds) {
	if (seconds === undefined) return '録音中';
	const minutes = Math.round(seconds / 60);
	return minutes >= 60 ? `${Math.floor(minutes / 60)}時間${minutes % 60}分` : `${minutes}分`;
}

/** @param {string} iso */
export function time(iso) {
	return new Date(iso).toLocaleTimeString('ja-JP', {
		hour: '2-digit',
		minute: '2-digit',
		second: '2-digit',
	});
}

/** @param {string} iso */
export function dateTime(iso) {
	return new Date(iso).toLocaleString('ja-JP', {
		year: 'numeric',
		month: 'numeric',
		day: 'numeric',
		hour: '2-digit',
		minute: '2-digit',
	});
}

/** 音の大きさ(dBFS)を、0から100の棒の長さにする。 @param {number} level */
export function meterValue(level) {
	return Math.round(Math.min(100, Math.max(0, ((level + 60) / 60) * 100)));
}
