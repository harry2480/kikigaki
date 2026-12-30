const EXIF_IFD = 0x8769;
const DATE_ORIGINAL = 0x9003;
const OFFSET_ORIGINAL = 0x9011;

/**
 * JPEGに書かれた撮影時刻。無いか読めなければnull。
 * 時差が書かれていなければ、この端末の時刻とみなす。
 * @param {ArrayBuffer} buffer ファイルの先頭 @returns {Date | null}
 */
export function takenAt(buffer) {
	try {
		return read(new DataView(buffer));
	} catch {
		// 壊れた値で範囲の外を読んだとき
		return null;
	}
}

/** @param {DataView} view */
function read(view) {
	if (view.getUint16(0) !== 0xffd8) return null;
	let offset = 2;
	while (view.getUint8(offset) === 0xff) {
		const marker = view.getUint8(offset + 1);
		// ここから先は画像の本体
		if (marker === 0xda) return null;
		if (marker === 0xe1 && ascii(view, offset + 4, 6) === 'Exif\0\0') {
			return readTiff(view, offset + 10);
		}
		offset += 2 + view.getUint16(offset + 2);
	}
	return null;
}

/** @param {DataView} view @param {number} base */
function readTiff(view, base) {
	const isLittle = ascii(view, base, 2) === 'II';
	/** @param {number} ifd @param {number} wanted 値の場所を返す */
	const find = (ifd, wanted) => {
		const count = view.getUint16(ifd, isLittle);
		for (let index = 0; index < count; index += 1) {
			const entry = ifd + 2 + index * 12;
			if (view.getUint16(entry, isLittle) === wanted) {
				return base + view.getUint32(entry + 8, isLittle);
			}
		}
		return null;
	};
	const exif = find(base + view.getUint32(base + 4, isLittle), EXIF_IFD);
	const date = exif === null ? null : find(exif, DATE_ORIGINAL);
	if (exif === null || date === null) return null;
	const match = /^(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)$/.exec(ascii(view, date, 19));
	if (!match) return null;
	const [, year, month, day, hour, minute, second] = match;
	const offset = find(exif, OFFSET_ORIGINAL);
	const zone = offset === null ? '' : ascii(view, offset, 6);
	const result = new Date(
		`${year}-${month}-${day}T${hour}:${minute}:${second}${/^[+-]\d\d:\d\d$/.test(zone) ? zone : ''}`,
	);
	return Number.isNaN(result.getTime()) ? null : result;
}

/** @param {DataView} view @param {number} offset @param {number} length */
function ascii(view, offset, length) {
	let text = '';
	for (let index = 0; index < length; index += 1) {
		text += String.fromCharCode(view.getUint8(offset + index));
	}
	return text;
}
