const SPOTS = 16;
const WIDTH = 65_536;

/** 読む所の始まり。全体に散らす。 @param {number} size @returns {number[]} */
export function spots(size) {
	const last = Math.max(0, size - WIDTH);
	return [
		...new Set(Array.from({ length: SPOTS }, (_, at) => Math.floor((last * at) / (SPOTS - 1)))),
	];
}

/**
 * ファイルの見分け。大きさと、散らした所の中身から求めるので、数GBの動画でもすぐに終わる。
 * 求められなければundefined。そのときは、取り込んだ後の音で見分ける。
 * @param {Blob} file @returns {Promise<string | undefined>}
 */
export async function fileKey(file) {
	try {
		const parts = spots(file.size).map((start) => file.slice(start, start + WIDTH));
		const data = await new Blob([`${file.size}:`, ...parts]).arrayBuffer();
		const digest = await crypto.subtle.digest('SHA-256', data);
		return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, '0')).join('');
	} catch {
		return undefined;
	}
}
