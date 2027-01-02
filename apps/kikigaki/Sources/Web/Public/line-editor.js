import { ApiError, api } from './api.js';
import { confirmSheet, element } from './dom.js';
import { setIcon, withText } from './icons.js';
import { isSend } from './lib/chat.js';
import { normalize, singleLine } from './lib/doubts.js';
import { time } from './lib/format.js';
import { isJapanese } from './lib/japanese.js';
import { soundAt } from './lib/listen.js';
import { continued, decorate } from './lib/marks.js';
import { halves, savedOffset } from './lib/split.js';
import { markIcon } from './mark-icons.js';
import { richNodes } from './rich-view.js';

/** @typedef {import("./api.js").Segment} Segment */

/**
 * 保存できていない書きかけ。講演の文章をブラウザに残さないよう、メモリにだけ持つ。
 * `problem` は保存できなかった理由。画面が切り替わって途中になっただけなら空。
 * @type {Map<number, {text: string, base: string, problem: string}>}
 */
const drafts = new Map();

const touch = matchMedia('(pointer: coarse)');

/** 装飾のボタン。区切り線で分ける組ごと。 @type {[import("./lib/marks.js").Mark, string][][]} */
const MARKS = [
	[
		['heading', '見出し'],
		['bold', '太字'],
		['italic', '斜体'],
		['strike', '打ち消し'],
		['quote', '引用'],
		['code', 'コード'],
		['link', 'リンク'],
	],
	[
		['numbers', '番号'],
		['bullets', '箇条書き'],
		['tasks', 'チェックリスト'],
	],
];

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
		/** @type {{id: number, input: HTMLTextAreaElement, preview: HTMLElement, base: string, isSent: boolean} | null} */
		this.current = null;
		/** 削除の確認を出している。 */
		this.isAsking = false;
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
		const preview = element('div', { className: 'preview rich', tabIndex: -1, hidden: true });
		preview.setAttribute('role', 'region');
		preview.setAttribute('aria-label', 'プレビュー');
		this.current = { id, input, preview, base: draft?.base ?? segment.text, isSent: false };
		input.addEventListener('input', (event) => {
			if (/** @type {InputEvent} */ (event).inputType === 'insertLineBreak') {
				const change = continued(input.value, input.selectionStart);
				if (change) replaceRange(input, change);
			}
			fit(input);
			draw(preview, input.value);
		});
		input.addEventListener('keydown', (event) => this.#key(event));
		preview.addEventListener('keydown', (event) => {
			if (event.key !== 'Escape') return;
			this.#finish(false);
			this.view.focus(id);
		});
		this.view.refresh(id);
		fit(input);
		input.focus();
		// 画面のキーボードに隠れないようにする
		if (touch.matches) input.scrollIntoView({ block: 'center' });
		const at = draft ? input.value.length : (caret ?? input.value.length);
		input.setSelectionRange(at, at);
	}

	/** 直している間の中身。直していなければnull。 @param {Segment} segment */
	body(segment) {
		if (this.current?.id !== segment.id) return null;
		const { input, preview } = this.current;
		const marks = element(
			'div',
			{ className: 'marks', role: 'toolbar', 'aria-label': '装飾' },
			...MARKS.map((group) =>
				element(
					'div',
					{},
					...group.map(([mark, label]) => {
						const button = plainButton('', () => applyMark(input, mark));
						button.append(markIcon(mark));
						button.setAttribute('aria-label', label);
						button.title = label;
						return button;
					}),
				),
			),
		);
		const write = plainButton('編集', () => turn(false));
		const look = plainButton('プレビュー', () => turn(true));
		/** 欄と仕上がりを切り替える。 @param {boolean} isLooking */
		const turn = (isLooking) => {
			write.setAttribute('aria-pressed', String(!isLooking));
			look.setAttribute('aria-pressed', String(isLooking));
			if (isLooking) draw(preview, input.value);
			// 先にカーソルを移す。欄が先に消えると、直し終えたと取り違える
			if (isLooking) preview.hidden = false;
			else input.hidden = false;
			(isLooking ? preview : input).focus();
			input.hidden = isLooking;
			preview.hidden = !isLooking;
			marks.hidden = isLooking;
			if (!isLooking) fit(input);
		};
		const isLooking = !preview.hidden;
		write.setAttribute('aria-pressed', String(!isLooking));
		look.setAttribute('aria-pressed', String(isLooking));
		marks.hidden = isLooking;
		const save = plainButton('保存', () => this.#finish(true));
		save.classList.add('save');
		const cancel = plainButton('やめる', () => this.#finish(false));
		const deletion = setIcon(
			plainButton('', () => this.#askDelete()),
			'trash',
			'この文を削除',
		);
		deletion.classList.add('bad');
		const { listen, replace, split, reassign } = this.view.options;
		const editor = element(
			'div',
			{ className: 'editor' },
			element(
				'div',
				{ className: 'frame' },
				element(
					'div',
					{ className: 'head' },
					element('div', { className: 'modes', role: 'group', 'aria-label': '表示' }, write, look),
					marks,
				),
				input,
				preview,
				element('p', { className: 'foot' }, 'Markdownが使えます'),
			),
			element('p', { className: 'keys' }, save, cancel),
			element(
				'p',
				{ className: 'keys more' },
				// カーソルのある所か、選んだ所から
				listen
					? setIcon(
							plainButton('', () =>
								listen(soundAt(segment, input.selectionStart, input.value.length)),
							),
							'listen',
							'音を聞く',
						)
					: null,
				replace
					? withText(
							setIcon(
								plainButton('', () => {
									const phrase = input.value.slice(input.selectionStart, input.selectionEnd);
									this.#finish(true);
									replace(phrase.trim());
								}),
								'swap',
								'語句を置き換える',
							),
							'置き換え',
						)
					: null,
				split ? plainButton('ここで分ける', () => this.#split(split)) : null,
				reassign
					? plainButton('話者を替える', () =>
							this.#leaveSaved().then((saved) => saved && reassign(saved)),
						)
					: null,
				segment.original === undefined
					? null
					: plainButton('機械の文に戻す', () => {
							input.value = segment.original ?? '';
							input.dispatchEvent(new Event('input'));
						}),
				deletion,
			),
			element(
				'p',
				{ className: 'hint wide-only' },
				'Enterで保存 ・ Shift+Enterで改行 ・ Escでやめる ・ ⌘Bで太字 ・ ⌘Iで斜体 ・ 文の端で↑↓を押すと前後の文へ',
			),
		);
		// ボタンの間や仕上がりを押しても、欄からカーソルを外さない
		editor.addEventListener('mousedown', (event) => {
			if (event.target !== input) event.preventDefault();
		});
		// 欄、仕上がり、ボタンの間で移っただけなら、直し続ける
		editor.addEventListener('focusout', (event) => {
			if (!(event.relatedTarget instanceof Node && editor.contains(event.relatedTarget))) {
				this.#blur(input, editor);
			}
		});
		return [editor];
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
		const isCommand = (event.metaKey || event.ctrlKey) && !event.shiftKey && !event.altKey;
		const key = event.key.toLowerCase();
		if (isCommand && (key === 'b' || key === 'i')) {
			event.preventDefault();
			applyMark(input, key === 'b' ? 'bold' : 'italic');
			return;
		}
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

	/** @param {HTMLTextAreaElement} input @param {HTMLElement} editor */
	#blur(input, editor) {
		// ほかのアプリに移っただけなら、戻ってきて続けられるようにする
		if (this.current?.input !== input || editor.contains(document.activeElement)) return;
		// 削除の確認を出しただけなら、書きかけを保存しない
		if (this.isAsking) return;
		this.#send();
		// すぐに行の高さを変えると、押した所がずれて、押したことにならない
		setTimeout(() => {
			if (this.current?.input === input) this.#finish(true);
		}, 200);
	}

	/** カーソルのある所か、選んだ所の前で分ける。 @param {(segment: Segment, offset: number) => void} split */
	async #split(split) {
		if (!this.current) return;
		const { value, selectionStart } = this.current.input;
		if (!halves(value, selectionStart)) {
			this.toast.show('後の文の初めの文字を選んでから、押してください');
			return;
		}
		const saved = await this.#leaveSaved();
		if (saved) split(saved, savedOffset(saved.text ?? '', value.slice(0, selectionStart)));
	}

	/** 直し終え、保存した文を返す。保存できなければundefined。 */
	async #leaveSaved() {
		if (!this.current) return undefined;
		const { id } = this.current;
		return (await this.#finish(true)) ? this.view.segment(id) : undefined;
	}

	/** 保存できたかを返す。 @param {boolean} isSaved */
	#finish(isSaved) {
		const { current } = this;
		if (!current) return Promise.resolve(false);
		const sending = isSaved ? this.#send() : Promise.resolve(false);
		if (!isSaved) drafts.delete(current.id);
		// 欄を外すときにもblurが起きるので、先に終わったことにする
		this.current = null;
		this.view.refresh(current.id);
		this.view.released();
		return sending;
	}

	/** 変わっていれば保存する。文がそのまま残るときと、保存できたときはtrue。 */
	#send() {
		const { current } = this;
		if (!current || current.isSent) return Promise.resolve(false);
		current.isSent = true;
		drafts.delete(current.id);
		const text = normalize(current.input.value);
		return text !== '' && text !== normalize(current.base)
			? this.#save(current.id, text, current.base)
			: Promise.resolve(true);
	}

	/** 残すときは、書きかけのまま続けられる。 */
	#askDelete() {
		const text = this.current && this.view.segment(this.current.id)?.text;
		if (!text) return;
		this.isAsking = true;
		const letters = [...singleLine(text)];
		const head = letters.length > 40 ? `${letters.slice(0, 40).join('')}…` : letters.join('');
		confirmSheet(
			'この文を削除しますか',
			`「${head}」と、その訳を消します。機械が文字にした文と音声は残ります。`,
			{ yes: '削除する', no: '残す', className: 'bad' },
			() => this.#delete(),
		).addEventListener('close', () => {
			this.isAsking = false;
			if (this.current)
				(this.current.input.hidden ? this.current.preview : this.current.input).focus();
		});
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
		if (!before) return false;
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
			return false;
		}
		this.toast.show('直しました', async () => {
			await api.editSegment(id, { text: textBefore(before), base: after.text ?? '' });
			view.put({ ...before, translation: undefined, translationStatus: after.translationStatus });
		});
		return true;
	}
}

/** 欄の高さを、文の長さに合わせる。隠れている間は測れない。 @param {HTMLTextAreaElement} input */
function fit(input) {
	if (input.hidden) return;
	input.style.height = 'auto';
	// 枠の分も足さないと、中が少し動いてしまう
	input.style.height = `${input.scrollHeight + input.offsetHeight - input.clientHeight}px`;
}

/** 保存したときの見え方を出す。 @param {HTMLElement} preview @param {string} text */
function draw(preview, text) {
	const nodes = richNodes(text);
	preview.replaceChildren(
		...(nodes.length > 0 ? nodes : [element('p', {}, text.trim() || '文がありません。')]),
	);
}

/** @param {HTMLTextAreaElement} input @param {import("./lib/marks.js").Mark} mark */
function applyMark(input, mark) {
	input.focus();
	replaceRange(input, decorate(input.value, input.selectionStart, input.selectionEnd, mark));
}

/** 欄の一部を替える。 @param {HTMLTextAreaElement} input @param {import("./lib/marks.js").Change} change */
function replaceRange(input, { from, to, text, start, end }) {
	const next = input.value.slice(0, from) + text + input.value.slice(to);
	input.setSelectionRange(from, to);
	// 打ったのと同じ扱いにして、⌘Zで戻せるようにする。使えないブラウザでは、直接入れ替える
	const isTyped = document.execCommand(text === '' ? 'delete' : 'insertText', false, text);
	if (!isTyped || input.value !== next) {
		input.value = next;
		input.dispatchEvent(new Event('input'));
	}
	input.setSelectionRange(start, end);
}

/** 押しても入力欄からカーソルが外れないボタン。 @param {string} label @param {() => void} action */
function plainButton(label, action) {
	const button = element('button', { type: 'button', className: 'plain' }, label);
	button.addEventListener('mousedown', (event) => event.preventDefault());
	button.addEventListener('click', action);
	return button;
}
