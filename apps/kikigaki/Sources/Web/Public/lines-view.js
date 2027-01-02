import { element } from './dom.js';
import { marks } from './lib/doubts.js';
import { time } from './lib/format.js';
import { isJapanese } from './lib/japanese.js';
import { draftLabel, isDraftShown, Lines } from './lib/lines.js';
import { speakerChange } from './lib/speakers.js';
import { LineEditor } from './line-editor.js';
import { richNodes, sourceOffset } from './rich-view.js';

/** 原文と訳の一覧。新しい分だけを足し、全体を描き直さない。 */
export class LinesView {
	/**
	 * @param {string} language 講演の言語
	 * @param {{extra?: (segment: import("./api.js").Segment) => Node | null,
	 *   toast?: import("./toast.js").Toast, review?: import("./views/review.js").Review,
	 *   released?: () => void,
	 *   play?: (position: number) => void,
	 *   listen?: (position: number) => void,
	 *   replace?: (phrase: string) => void,
	 *   split?: (segment: import("./api.js").Segment, offset: number) => void,
	 *   reassign?: (segment: import("./api.js").Segment) => void,
	 *   speakers?: import("./api.js").Speaker[],
	 *   nameSpeaker?: (speaker: import("./api.js").Speaker | undefined, segment: import("./api.js").Segment) => void,
	 *   deletePhoto?: (photo: import("./api.js").Photo) => void}} [options]
	 *   `extra` は各行に足すもの。`toast` があれば、文を押すとその場で直せる。`review` があれば、
	 *   怪しい所に印を付ける。`released` は、直し終えて行を作り直せるようになったときに呼ぶ。`play` があれば、時刻を押すとその位置を渡す。
	 *   `listen` があれば、直している間に、その文の音を聞ける。
	 *   `replace` があれば、直している間に選んだ語句を渡す。`split` と `reassign` があれば、
	 *   直している間に、文を分けるか話者を替えられる。`speakers` があれば、話者が変わる所に
	 *   名前を出し、押すと `nameSpeaker` に渡す。分からない話者は、undefinedで渡す
	 */
	constructor(language, options = {}) {
		this.node = element('ol', { className: 'lines' });
		this.lines = new Lines();
		this.language = language === 'auto' ? '' : language;
		this.options = options;
		this.editor = options.toast ? new LineEditor(this, options.toast) : null;
		/** @type {import("./api.js").Draft | undefined} */
		this.draft = undefined;
		this.draftText = element('p', { className: 'original' });
		this.draftTime = element('time');
		this.draftRow = element('li', { className: 'draft' }, this.draftTime, this.draftText);
	}

	/** 話している途中の文を、一番下に出す。 @param {import("./api.js").Draft | undefined} draft */
	setDraft(draft) {
		this.draft = draft;
		const isShown = isDraftShown(this.lines.items, draft);
		// 書きかけの文がある間は、同じ所の「文字起こし中」を出さない
		for (const [index, { kind, position, value }] of this.lines.items.entries()) {
			if (kind !== 'segment' || value.text !== undefined || value.status === 'failed') continue;
			const row = /** @type {HTMLElement} */ (this.node.children[index]);
			row.hidden = isShown && position === draft?.position;
		}
		if (!isShown || !draft) {
			this.draftRow.remove();
			return;
		}
		const text = draftLabel(draft.text);
		if (this.draftText.textContent !== text) this.draftText.textContent = text;
		this.draftText.lang = isJapanese(draft.text) ? 'ja' : this.language;
		this.draftTime.dateTime = draft.at;
		this.draftTime.textContent = time(draft.at);
		if (!this.draftRow.isConnected || this.node.lastChild !== this.draftRow) {
			this.node.append(this.draftRow);
		}
	}

	/**
	 * @param {import("./api.js").Segment[]} segments
	 * @param {import("./api.js").Talk | undefined} talk 一時停止と写真を持つ講演
	 */
	add(segments, talk) {
		for (const pause of talk?.pauses ?? []) this.#put('pause', pause);
		for (const photo of talk?.photos ?? []) this.#put('photo', photo);
		for (const segment of segments) this.#put('segment', segment);
		this.setDraft(this.draft);
	}

	/** 直している途中で、作り直すと書きかけが消える行があるか。 */
	get isHeld() {
		return this.lines.items.some(({ kind, id }) => kind === 'segment' && this.#isHeld(id));
	}

	/** @param {number} id */
	#isHeld(id) {
		return this.editor?.current?.id === id || this.options.review?.isHeld(id) === true;
	}

	released() {
		this.options.released?.();
	}

	/** この一覧を使い終えるときに呼ぶ。 */
	leave() {
		this.editor?.leave();
	}

	/** 音声の順。 @returns {import("./api.js").Segment[]} */
	segments() {
		return this.lines.items.filter(({ kind }) => kind === 'segment').map(({ value }) => value);
	}

	/** @param {number} id */
	segment(id) {
		return this.segments().find((segment) => segment.id === id);
	}

	/** 前か後の、文字になった文。 @param {number} id @param {number} step */
	neighbor(id, step) {
		const spoken = this.segments().filter(({ text }) => text);
		return spoken[spoken.findIndex((segment) => segment.id === id) + step];
	}

	/** @param {import("./api.js").Segment} segment */
	put(segment) {
		this.#put('segment', segment);
	}

	/** 今の中身で行を作り直す。 @param {number} id */
	refresh(id) {
		const index = this.#index(id);
		if (index >= 0) this.#replace(index, this.#segmentRow(this.lines.items[index].value, index));
	}

	/** @param {number} id */
	focus(id) {
		this.#sentence(id)?.focus({ preventScroll: true });
	}

	/** @param {number} id */
	scrollTo(id) {
		this.node.children[this.#index(id)]?.scrollIntoView({
			block: 'center',
			behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth',
		});
	}

	/** この文を、しばらく目立たせて見せる。 @param {number} id */
	cite(id) {
		this.scrollTo(id);
		const row = this.node.children[this.#index(id)];
		for (const other of this.node.querySelectorAll('.cited')) other.classList.remove('cited');
		row?.classList.add('cited');
		setTimeout(() => row?.classList.remove('cited'), 4000);
		this.focus(id);
	}

	/** @param {number} id */
	#index(id) {
		return this.lines.items.findIndex((line) => line.kind === 'segment' && line.id === id);
	}

	/** @param {number} id @returns {HTMLElement | null | undefined} */
	#sentence(id) {
		return this.node.children[this.#index(id)]?.querySelector('.original');
	}

	/** 選んだ範囲が、どの文の何文字目からか。文の中から始まっていなければnull。 @param {Range} range */
	locate(range) {
		const start = range.startContainer;
		const sentence = (start instanceof Element ? start : start.parentElement)?.closest(
			'.original, .translation',
		);
		const row = sentence?.closest('li');
		const line = row && this.lines.items[[...this.node.children].indexOf(row)];
		if (!sentence || line?.kind !== 'segment' || !line.value.text) return null;
		const isOriginal = sentence.matches('.original');
		// 次の文まで選んでいても、初めの文の分だけを使う
		const inside = range.cloneRange();
		if (!sentence.contains(range.endContainer)) inside.setEnd(sentence, sentence.childNodes.length);
		const phrase = inside.toString().trim();
		if (phrase === '') return null;
		return {
			segment: line.value,
			offset: isOriginal
				? sourceOffset(
						/** @type {HTMLElement} */ (sentence),
						range.startContainer,
						range.startOffset,
					)
				: 0,
			length: line.value.text.length,
			// 太字の境目などをまたいで選ぶと、生の文には無い語句になる
			phrase: isOriginal && line.value.text.includes(phrase) ? phrase : '',
		};
	}

	/** @param {number} index @param {HTMLElement} row */
	#replace(index, row) {
		const current = this.node.children[index];
		const hasFocus = current.querySelector('.original') === document.activeElement;
		current.replaceWith(row);
		const sentence = /** @type {HTMLElement | null} */ (row.querySelector('.original'));
		if (hasFocus) sentence?.focus({ preventScroll: true });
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

	/** 一番新しい、文字になった文。書きかけの文があればそれ。 @returns {string} */
	latest() {
		if (this.draftRow.parentNode) return this.draftText.textContent ?? '';
		return (
			this.lines.items.findLast((line) => line.kind === 'segment' && line.value.text)?.value.text ??
			''
		);
	}

	/** @param {import("./lib/lines.js").Kind} kind @param {any} value */
	#put(kind, value) {
		const { index, isNew, before } = this.lines.put(kind, value);
		// 直している間に届いた変化は、直し終えたときに出す
		if (!isNew && kind === 'segment' && this.#isHeld(value.id)) return;
		const row =
			kind === 'pause'
				? pauseRow(value)
				: kind === 'photo'
					? this.#photoRow(value)
					: this.#segmentRow(value, index);
		if (isNew) this.node.insertBefore(row, this.node.children[index] ?? null);
		else this.#replace(index, row);
		// 文が増えたり消えたりするか、話者が替わると、次の行に話者の名前を出すかも変わる
		if (
			kind === 'segment' &&
			(isNew || (before.text === '') !== (value.text === '') || before.speaker !== value.speaker)
		) {
			const next = this.lines.items.slice(index + 1).find((line) => line.value.text);
			if (next && !this.#isHeld(next.id)) this.refresh(next.id);
		}
	}

	/** @param {import("./api.js").Segment} segment */
	#time(segment) {
		const label = time(segment.at);
		const node = element('time', { dateTime: segment.at }, label);
		const { play } = this.options;
		if (!play) return node;
		const button = element('button', { type: 'button', 'aria-label': `${label}から再生` }, label);
		button.addEventListener('click', () => play(segment.position));
		node.replaceChildren(button);
		return node;
	}

	/** 押すとその場で直せる文。怪しい語句は、押すと候補を出すボタンにする。 @param {import("./api.js").Segment} segment @param {string} lang */
	#original(segment, lang) {
		const { editor } = this;
		const { review } = this.options;
		const source = segment.text ?? '';
		const parts = review ? marks(segment) : [{ text: source, doubt: null }];
		/** 生の文の一部に、怪しい語句の印を付ける。 @param {string} text @param {number} at */
		const fill = (text, at) => {
			let from = 0;
			return parts.flatMap((part) => {
				const start = Math.max(from, at);
				from += part.text.length;
				const end = Math.min(from, at + text.length);
				if (start >= end) return [];
				const shown = source.slice(start, end);
				const { doubt } = part;
				if (!doubt || !review) return [shown];
				const isNow = review.current === doubt.id;
				const mark = element(
					'button',
					{ type: 'button', className: `mark ${isNow ? 'now' : ''}`, 'aria-expanded': isNow },
					shown,
				);
				mark.addEventListener('click', (event) => {
					event.stopPropagation();
					review.select(doubt.id);
				});
				return [mark];
			});
		};
		// 機械の文にある記号は、Markdownとみなさない
		const rich = segment.original === undefined ? [] : richNodes(source, fill);
		const node =
			rich.length > 0
				? element('div', { className: 'original rich', lang }, ...rich)
				: element('p', { className: 'original', lang }, ...fill(source, 0));
		if (!editor) return node;
		node.tabIndex = 0;
		node.title = '押すと、その場で直せます';
		node.addEventListener('click', (event) => {
			// コピーのために文字を選んだときは、直し始めない
			if (String(getSelection()) === '') editor.open(segment.id, caretAt(node, event));
		});
		node.addEventListener('keydown', (event) => {
			if (event.key !== 'Enter' || event.target !== node) return;
			event.preventDefault();
			editor.open(segment.id);
		});
		return node;
	}

	/** @param {import("./api.js").Photo} photo */
	#photoRow(photo) {
		const label = time(photo.takenAt);
		const { deletePhoto } = this.options;
		const url = `/api/photos/${photo.id}`;
		const remove = element(
			'button',
			{ type: 'button', className: 'text', hidden: !deletePhoto },
			'写真を消す',
		);
		remove.addEventListener('click', () => deletePhoto?.(photo));
		return element(
			'li',
			{ className: 'photo' },
			element('time', { dateTime: photo.takenAt }, label),
			element(
				'div',
				{},
				element(
					'a',
					{ href: url, target: '_blank', rel: 'noopener' },
					element('img', { src: url, alt: `${label}に撮ったスライド`, loading: 'lazy' }),
				),
				remove,
			),
		);
	}

	/** 話者が変わる所にだけ出す名前。 @param {import("./api.js").Segment} segment @param {number} index */
	#speaker(segment, index) {
		const { speakers = [], nameSpeaker } = this.options;
		const before = this.lines.items
			.slice(0, index)
			.findLast((line) => line.kind === 'segment' && line.value.text !== '');
		const change = speakerChange(speakers, before?.value, segment);
		if (!change) return null;
		const { label, speaker } = change;
		if (!nameSpeaker) return element('p', { className: 'speaker' }, label);
		const button = element(
			'button',
			{
				type: 'button',
				className: 'text',
				'aria-label': speaker ? `${label}の名前を変更` : '話者を選ぶ',
			},
			label,
		);
		button.addEventListener('click', () => nameSpeaker(speaker, segment));
		return element('p', { className: 'speaker' }, button);
	}

	/** @param {import("./api.js").Segment} segment @param {number} index */
	#segmentRow(segment, index) {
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
				: this.#original(segment, isOnly ? 'ja' : this.language);
		const editing = this.editor?.body(segment);
		const review = this.options.review?.body(segment);
		const speaker = this.#speaker(segment, index);
		// 文字にした結果が空の区間は、声ではなかったとみなして隠す
		return element(
			'li',
			{
				hidden: text === '',
				className: [isOnly && 'only', speaker && 'has-speaker', review && 'now']
					.filter(Boolean)
					.join(' '),
			},
			speaker,
			this.#time(segment),
			...(editing ?? [original]),
			text === undefined || isOnly ? null : translation(segment),
			this.editor?.notice(segment),
			review,
			this.options.extra?.(segment),
		);
	}
}

/** 押した所が、文の何文字目か。分からなければundefined。 @param {HTMLElement} node @param {MouseEvent} event */
function caretAt(node, event) {
	const caret = document.caretRangeFromPoint?.(event.clientX, event.clientY);
	if (!caret || !node.contains(caret.startContainer)) return undefined;
	return sourceOffset(node, caret.startContainer, caret.startOffset);
}

/** @param {import("./api.js").Segment} segment */
function translation(segment) {
	if (segment.translation) {
		const rich = segment.original === undefined ? [] : richNodes(segment.translation);
		return rich.length > 0
			? element('div', { className: 'translation rich' }, ...rich)
			: element('p', { className: 'translation' }, segment.translation);
	}
	return segment.translationStatus === 'failed'
		? element('p', { className: 'translation state bad' }, '翻訳に失敗しました')
		: element(
				'p',
				{ className: 'translation state' },
				segment.original === undefined ? '翻訳中' : '訳し直しています',
			);
}

/** @param {import("./api.js").Pause} pause */
function pauseRow(pause) {
	const range = pause.resumedAt
		? `${time(pause.pausedAt)}に一時停止、${time(pause.resumedAt)}に再開（この間の音は保存していません）`
		: 'ここで一時停止（この間の音は保存しません）';
	return element('li', { className: 'pause' }, range);
}
