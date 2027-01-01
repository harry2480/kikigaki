import { ApiError, api } from './api.js';
import { element } from './dom.js';
import { isSend } from './lib/chat.js';
import { normalize } from './lib/doubts.js';
import { time } from './lib/format.js';
import { isJapanese } from './lib/japanese.js';
import { soundAt } from './lib/listen.js';

/** @typedef {import("./api.js").Segment} Segment */

/**
 * 保存できていない書きかけ。講演の文章をブラウザに残さないよう、メモリにだけ持つ。
 * `problem` は保存できなかった理由。画面が切り替わって途中になっただけなら空。
 * @type {Map<number, {text: string, base: string, problem: string}>}
 */
const drafts = new Map();

const touch = matchMedia('(pointer: coarse)');

/** 直した後の区間。訳はサーバーから届くまで空にする。 @param {Segment} segment @param {string} text @returns {Segment} */
export function edited(segment, text) {
	const machine = segment.original ?? segment.text;
	return {
		...segment,
		text,
		original: text === machine ? undefined : machine,
		translation: undefined,
		translationStatus: isJapanese(text) ? 'done' : 'pending',
	};
}

/** 直す前に戻すために送る文。直していなかったのなら、機械の文に戻す。 @param {Segment} before */
export const textBefore = (before) => (before.original === undefined ? undefined : before.text);

/** 一覧の中で、文をその場で直す。一度に直すのは1つだけ。 */
export class LineEditor {
	/** @param {import("./lines-view.js").LinesView} view @param {import("./toast.js").Toast} toast */
	constructor(view, toast) {
		this.view = view;
		this.toast = toast;
		/** @type {{id: number, input: HTMLTextAreaElement, base: string, isSent: boolean} | null} */
		this.current = null;
	}

	/** @param {number} id @param {number} [caret] カーソルを置く位置。無ければ最後 */
	open(id, caret) {
		if (this.current) this.#finish(true);
		const segment = this.view.segment(id);
		if (!segment?.text) return;
		const draft = drafts.get(id);
		const input = element('textarea', {
			className: 'inline-edit',
			rows: 1,
			enterKeyHint: touch.matches ? 'enter' : 'done',
			maxLength: 5000,
			value: draft?.text ?? segment.text,
			'aria-label': `${time(segment.at)}の文`,
		});
		this.current = { id, input, base: draft?.base ?? segment.text, isSent: false };
		input.addEventListener('input', fit);
		input.addEventListener('keydown', (event) => this.#key(event));
		input.addEventListener('blur', () => this.#blur(input));
		this.view.refresh(id);
		fit();
		input.focus();
		const at = draft ? input.value.length : (caret ?? input.value.length);
		input.setSelectionRange(at, at);

		function fit() {
			input.style.height = 'auto';
			input.style.height = `${input.scrollHeight}px`;
		}
	}

	/** 直している間の中身。直していなければnull。 @param {Segment} segment */
	body(segment) {
		if (this.current?.id !== segment.id) return null;
		const { input } = this.current;
		const cancel = plainButton('やめる', () => this.#finish(false));
		cancel.classList.add('narrow');
		const deletion = plainButton('この文を削除', () => this.#delete());
		deletion.classList.add('bad');
		const { listen, replace } = this.view.options;
		return [
			input,
			element(
				'p',
				{ className: 'keys' },
				element(
					'span',
					{ className: 'wide-only' },
					'Markdownで書けます ・ Enterで保存 ・ Shift+Enterで改行 ・ Escでやめる ・ 文の端で↑↓を押すと前後の文へ',
				),
				element('span', { className: 'narrow' }, 'Markdownで書けます。ほかの所を押すと保存します'),
				cancel,
				// カーソルのある所か、選んだ所から
				listen
					? plainButton('音を聞く', () =>
							listen(soundAt(segment, input.selectionStart, input.value.length)),
						)
					: null,
				replace
					? plainButton('語句を置き換える', () => {
							const phrase = input.value.slice(input.selectionStart, input.selectionEnd);
							this.#finish(true);
							replace(phrase.trim());
						})
					: null,
				segment.original === undefined
					? null
					: plainButton('機械の文に戻す', () => {
							input.value = segment.original ?? '';
							input.dispatchEvent(new Event('input'));
						}),
				deletion,
			),
		];
	}

	/** 保存できていない書きかけの知らせ。無ければnull。 @param {Segment} segment */
	notice(segment) {
		const draft = drafts.get(segment.id);
		if (!draft || this.current?.id === segment.id) return null;
		return element(
			'p',
			{ className: 'unsaved', role: 'status' },
			element(
				'span',
				{},
				draft.problem === ''
					? '直しかけの文があります。'
					: `保存できませんでした。${draft.problem}。`,
			),
			plainButton('続きを直す', () => this.open(segment.id)),
			plainButton('捨てる', () => {
				drafts.delete(segment.id);
				this.view.refresh(segment.id);
			}),
		);
	}

	/** 一覧がなくなる。書きかけは保存せずに覚えておき、また開いたときに続きから直せるようにする。 */
	leave() {
		const { current } = this;
		this.current = null;
		if (!current || current.isSent || normalize(current.input.value) === normalize(current.base)) {
			return;
		}
		drafts.set(current.id, { text: current.input.value, base: current.base, problem: '' });
	}

	/** @param {KeyboardEvent} event */
	#key(event) {
		const { current } = this;
		// 変換を決めるEnterでは保存しない。Safariでは isComposing が先にfalseになる
		if (!current || event.isComposing || event.keyCode === 229) return;
		const { id, input } = current;
		const isSaving = isSend(event, touch.matches);
		if (isSaving || event.key === 'Escape') {
			event.preventDefault();
			this.#finish(isSaving);
			this.view.focus(id);
			return;
		}
		const isCaret = input.selectionStart === input.selectionEnd;
		const step =
			event.key === 'ArrowDown' && isCaret && input.selectionStart === input.value.length
				? 1
				: event.key === 'ArrowUp' && isCaret && input.selectionStart === 0
					? -1
					: 0;
		const next = step === 0 ? undefined : this.view.neighbor(id, step);
		if (!next) return;
		event.preventDefault();
		this.open(next.id, step > 0 ? 0 : undefined);
	}

	/** @param {HTMLTextAreaElement} input */
	#blur(input) {
		// ほかのアプリに移っただけなら、戻ってきて続けられるようにする
		if (this.current?.input !== input || document.activeElement === input) return;
		this.#send();
		// すぐに行の高さを変えると、押した所がずれて、押したことにならない
		setTimeout(() => {
			if (this.current?.input === input) this.#finish(true);
		}, 200);
	}

	/** @param {boolean} isSaved */
	#finish(isSaved) {
		const { current } = this;
		if (!current) return;
		if (isSaved) this.#send();
		else drafts.delete(current.id);
		// 欄を外すときにもblurが起きるので、先に終わったことにする
		this.current = null;
		this.view.refresh(current.id);
		this.view.released();
	}

	#send() {
		const { current } = this;
		if (!current || current.isSent) return;
		current.isSent = true;
		drafts.delete(current.id);
		const text = normalize(current.input.value);
		if (text !== '' && text !== normalize(current.base)) this.#save(current.id, text, current.base);
	}

	/** 書きかけは捨て、保存されている文を消す。 */
	async #delete() {
		const { current, view } = this;
		const before = current && view.segment(current.id);
		if (!before) return;
		const { id } = before;
		const base = before.text ?? '';
		this.#finish(false);
		view.put(edited(before, ''));
		try {
			await api.deleteSegment(id, base);
		} catch (error) {
			const isStale = error instanceof ApiError && error.status === 409;
			const detail = isStale ? await api.talk(before.talkId).catch(() => null) : null;
			view.put(detail?.segments.find((item) => item.id === id) ?? before);
			this.toast.show(
				`削除できませんでした。${error instanceof Error ? error.message : '処理に失敗しました'}`,
			);
			return;
		}
		this.toast.show('文を削除しました', async () => {
			await api.editSegment(id, { text: textBefore(before), base: '' });
			view.put({
				...before,
				translation: undefined,
				translationStatus: isJapanese(base) ? 'done' : 'pending',
			});
		});
	}

	/** @param {number} id @param {string} text @param {string} base */
	async #save(id, text, base) {
		const { view } = this;
		const before = view.segment(id);
		if (!before) return;
		const isMachine = text === normalize(before.original ?? before.text ?? '');
		const after = edited(before, isMachine ? (before.original ?? before.text ?? '') : text);
		view.put(after);
		try {
			await api.editSegment(id, { text: isMachine ? undefined : text, base });
		} catch (error) {
			let problem = error instanceof Error ? error.message : '処理に失敗しました';
			let current = before;
			if (error instanceof ApiError && error.status === 409) {
				const detail = await api.talk(before.talkId).catch(() => null);
				current = detail?.segments.find((item) => item.id === id) ?? before;
				problem += '。今の文を確かめてから、続きを直してください';
			}
			drafts.set(id, { text, base: current.text ?? base, problem });
			view.put(current);
			return;
		}
		this.toast.show('直しました', async () => {
			await api.editSegment(id, { text: textBefore(before), base: after.text ?? '' });
			view.put({ ...before, translation: undefined, translationStatus: after.translationStatus });
		});
	}
}

/** 押しても入力欄からカーソルが外れないボタン。 @param {string} label @param {() => void} action */
function plainButton(label, action) {
	const button = element('button', { type: 'button', className: 'plain' }, label);
	button.addEventListener('mousedown', (event) => event.preventDefault());
	button.addEventListener('click', action);
	return button;
}
