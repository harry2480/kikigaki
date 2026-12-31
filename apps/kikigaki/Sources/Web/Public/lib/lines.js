/**
 * 1つの講演の、原文、一時停止、写真の並び。
 *
 * 同じ番号を2回受け取っても1つにし、音声の位置の順に並べる。
 * @typedef {"pause" | "photo" | "segment"} Kind
 * @typedef {{key: string, kind: Kind, position: number, id: number, value: any}} Line
 */

const ORDER = ['pause', 'photo', 'segment'];

/** 位置が同じなら、一時停止、写真、文の順にする。 @param {Line} a @param {Line} b */
export function compare(a, b) {
	if (a.position !== b.position) return a.position - b.position;
	if (a.kind !== b.kind) return ORDER.indexOf(a.kind) - ORDER.indexOf(b.kind);
	return a.id - b.id;
}

export class Lines {
	constructor() {
		/** @type {Line[]} */
		this.items = [];
	}

	/**
	 * 入れるか置き換える。
	 * @param {Kind} kind @param {any} value
	 * @returns {{line: Line, index: number, isNew: boolean, before?: any}} `before` は置き換える前の中身
	 */
	put(kind, value) {
		const line = {
			key: `${kind}-${value.id}`,
			kind,
			position: value.position,
			id: value.id,
			value,
		};
		const found = this.items.findIndex((item) => item.key === line.key);
		if (found >= 0) {
			const before = this.items[found].value;
			this.items[found] = line;
			return { line, index: found, isNew: false, before };
		}
		// ほとんどは末尾に足すので、後ろから場所を探す
		let index = this.items.length;
		while (index > 0 && compare(this.items[index - 1], line) > 0) index -= 1;
		this.items.splice(index, 0, line);
		return { line, index, isNew: true };
	}
}

/**
 * 書きかけの文を出すか。同じ所から後ろの正式な文字起こしが済んでいれば、もう要らない。
 * @param {Line[]} items @param {import("../api.js").Draft | undefined} draft
 */
export function isDraftShown(items, draft) {
	return (
		draft !== undefined &&
		!items.some(
			({ kind, position, value }) =>
				kind === 'segment' &&
				position >= draft.position &&
				(value.text !== undefined || value.status === 'failed'),
		)
	);
}

/** 書きかけの印を付ける。途中で切った音声には、文末でなくても句点が付くので外す。 @param {string} text */
export function draftLabel(text) {
	return `${text.replace(/[.。,、]+$/, '')}…`;
}

/** 一番下を読んでいるか。 @param {number} top @param {number} height @param {number} full */
export function isAtBottom(top, height, full) {
	return full - top - height < 40;
}
