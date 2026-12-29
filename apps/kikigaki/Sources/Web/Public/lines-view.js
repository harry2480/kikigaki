import { element } from './dom.js';
import { time } from './lib/format.js';
import { isJapanese } from './lib/japanese.js';
import { Lines } from './lib/lines.js';

/** 原文と訳の一覧。新しい分だけを足し、全体を描き直さない。 */
export class LinesView {
	/**
	 * @param {string} language 講演の言語
	 * @param {(segment: import("./api.js").Segment) => Node | null} [extra] 各行に足すもの
	 */
	constructor(language, extra = () => null) {
		this.node = element('ol', { className: 'lines' });
		this.lines = new Lines();
		this.language = language === 'auto' ? '' : language;
		this.extra = extra;
	}

	/** @param {import("./api.js").Segment[]} segments @param {import("./api.js").Pause[]} pauses */
	add(segments, pauses) {
		for (const pause of pauses) this.#put('pause', pause);
		for (const segment of segments) this.#put('segment', segment);
	}

	/** @param {"text" | "translation"} name 訳が無ければ、日本語の原文を使う */
	text(name) {
		return this.lines.items
			.filter((line) => line.kind === 'segment')
			.map(({ value }) =>
				name === 'translation'
					? (value.translation ?? (isJapanese(value.text ?? '') ? value.text : ''))
					: value.text,
			)
			.filter(Boolean)
			.join('\n');
	}

	/** @param {"segment" | "pause"} kind @param {any} value */
	#put(kind, value) {
		const { index, isNew } = this.lines.put(kind, value);
		const row = kind === 'pause' ? pauseRow(value) : this.#segmentRow(value);
		const current = this.node.children[index];
		if (isNew) this.node.insertBefore(row, current ?? null);
		else current.replaceWith(row);
	}

	/** @param {import("./api.js").Segment} segment */
	#segmentRow(segment) {
		const { text } = segment;
		const hasFailed = segment.status === 'failed';
		// 日本語の文は訳さないので、原文だけを読む文として出す
		const isOnly = text !== undefined && !segment.translation && isJapanese(text);
		const original =
			text === undefined
				? element(
						'p',
						{ className: hasFailed ? 'original state bad' : 'original state' },
						hasFailed ? '文字起こしに失敗しました' : '文字起こし中',
					)
				: element('p', { className: 'original', lang: isOnly ? 'ja' : this.language }, text);
		// 文字にした結果が空の区間は、声ではなかったとみなして隠す
		return element(
			'li',
			{ hidden: text === '', className: isOnly ? 'only' : '' },
			element('time', { dateTime: segment.at }, time(segment.at)),
			original,
			text === undefined || isOnly ? null : translation(segment),
			this.extra(segment),
		);
	}
}

/** @param {import("./api.js").Segment} segment */
function translation(segment) {
	if (segment.translation) return element('p', { className: 'translation' }, segment.translation);
	return segment.translationStatus === 'failed'
		? element('p', { className: 'translation state bad' }, '翻訳に失敗しました')
		: element('p', { className: 'translation state' }, '翻訳中');
}

/** @param {import("./api.js").Pause} pause */
function pauseRow(pause) {
	const range = pause.resumedAt
		? `${time(pause.pausedAt)}に一時停止、${time(pause.resumedAt)}に再開（この間の音は保存していません）`
		: 'ここで一時停止（この間の音は保存しません）';
	return element('li', { className: 'pause' }, range);
}
