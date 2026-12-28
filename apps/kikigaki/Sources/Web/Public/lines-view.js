import { element } from './dom.js';
import { time } from './lib/format.js';
import { Lines } from './lib/lines.js';

/** 原文と訳の一覧。新しい分だけを足し、全体を描き直さない。 */
export class LinesView {
	/** @param {(segment: import("./api.js").Segment) => Node | null} [extra] 各行に足すもの */
	constructor(extra = () => null) {
		this.node = element('ol', { className: 'lines' });
		this.lines = new Lines();
		this.extra = extra;
	}

	/** @param {import("./api.js").Segment[]} segments @param {import("./api.js").Pause[]} pauses */
	add(segments, pauses) {
		for (const pause of pauses) this.#put('pause', pause);
		for (const segment of segments) this.#put('segment', segment);
	}

	/** @param {"segment" | "pause"} kind @param {any} value */
	#put(kind, value) {
		const { index, isNew } = this.lines.put(kind, value);
		const row = kind === 'pause' ? pauseRow(value) : segmentRow(value, this.extra(value));
		const current = this.node.children[index];
		if (isNew) this.node.insertBefore(row, current ?? null);
		else current.replaceWith(row);
	}
}

/** @param {import("./api.js").Pause} pause */
function pauseRow(pause) {
	const end = pause.resumedAt ? `${time(pause.resumedAt)}に再開` : '再開していません';
	return element(
		'li',
		{ className: 'pause' },
		element('time', { dateTime: pause.pausedAt }, time(pause.pausedAt)),
		element('p', {}, `一時停止 (${end})`),
	);
}

/** @param {import("./api.js").Segment} segment @param {Node | null} extra */
function segmentRow(segment, extra) {
	const pending = { pending: '文字起こしの順番待ち', processing: '文字起こし中' };
	const text =
		segment.text ??
		(segment.status === 'failed' ? '文字起こしに失敗しました' : (pending[segment.status] ?? ''));
	const hasTranslation = Boolean(segment.translation);
	// 文字にした結果が空の区間は、声ではなかったとみなして隠す
	return element(
		'li',
		{ hidden: segment.text === '' },
		element('time', { dateTime: segment.at }, time(segment.at)),
		element(
			'p',
			{
				className:
					segment.text === undefined ? 'muted' : `original${hasTranslation ? ' translated' : ''}`,
			},
			text,
		),
		hasTranslation ? element('p', { className: 'translation' }, segment.translation) : null,
		segment.translationStatus === 'failed'
			? element('p', { className: 'bad' }, '翻訳に失敗しました')
			: null,
		extra,
	);
}
