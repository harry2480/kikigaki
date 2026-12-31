/** 見積もりより何秒前から聞かせるか。話す速さと間で、見積もりは数秒ずれる。 */
const LEAD = 3;

/**
 * 文の中のある文字を話している、録音の中の位置(秒)。
 * 語ごとの時刻は無いので、文字の割合から見積もり、通り過ぎないよう少し前にする。
 * @param {{position: number, seconds: number}} segment
 * @param {number} offset 何文字目か @param {number} length 文の長さ
 */
export function soundAt({ position, seconds }, offset, length) {
	const share = length > 0 ? Math.min(offset / length, 1) : 0;
	return position + Math.max(0, seconds * share - LEAD);
}
