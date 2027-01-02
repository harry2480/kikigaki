import { api } from '../api.js';
import { actionButton, element, run } from '../dom.js';
import {
	fixes,
	nextPhrase,
	normalize,
	occurrences,
	phrases,
	placeFrom,
	places,
	replacePhrase,
	singleLine,
} from '../lib/doubts.js';
import { edited, textBefore } from '../line-editor.js';
import { loading } from '../progress-view.js';

/** @typedef {import("../lib/doubts.js").Place} Place */

/** 聞き取りが怪しい所を、1つずつ確かめる。上の帯と、文の下に出す候補を持つ。 */
export class Review {
	/**
	 * @param {number} talkId @param {import("../toast.js").Toast} toast
	 * @param {{play?: (position: number) => void, showOriginal: () => void,
	 *   replace: (phrase: string, value: string) => void, showFixes: () => void,
	 *   changed: () => void}} options
	 *   `play` は音を聞けるときだけ渡す。`showOriginal` は原文の一覧を出す。
	 *   `replace` は、語句が出てくる所を並べて選ばせる。`showFixes` は、自動で直した所を並べる。`changed` は、残りが変わりうるたびに呼ぶ
	 */
	constructor(talkId, toast, options) {
		this.node = element('div', { className: 'review-bar', hidden: true });
		this.talkId = talkId;
		this.toast = toast;
		this.options = options;
		/** @type {import("../lines-view.js").LinesView | null} */
		this.view = null;
		/** @type {import("../api.js").Talk | null} */
		this.talk = null;
		/** 今確かめている所。 @type {number | null} */
		this.current = null;
		/** @type {{id: number, node: HTMLElement, count: Text, all: HTMLElement} | null} */
		this.panel = null;
		this.shown = '';
	}

	#places() {
		return places(this.view?.segments() ?? []);
	}

	/** 自分で書いている間は、行を作り直さない。 @param {number} segmentId */
	isHeld(segmentId) {
		return (
			this.view?.segment(segmentId)?.doubts.some((doubt) => doubt.id === this.current) === true &&
			this.panel?.node.querySelector('form') != null
		);
	}

	// MARK: 帯

	/** 一覧か講演が変わった後に呼ぶ。 */
	draw() {
		this.options.changed();
		const { talk } = this;
		const list = this.#places();
		if (this.current !== null && !list.some(({ doubt }) => doubt.id === this.current)) {
			this.current = null;
		}
		const count = phrases(list).length;
		const isAnyChecked = this.view
			?.segments()
			.some(({ doubts }) => doubts.some((doubt) => doubt.isChecked));
		const fixed = fixes(this.view?.segments() ?? []).length;
		// 分け方が決まるまで、探し始めない
		const isFinding =
			talk?.doubtStatus === 'processing' ||
			(talk?.doubtStatus === 'pending' && talk.divisionStatus === undefined);
		const state = !talk
			? ''
			: count > 0
				? `left ${count} ${this.current !== null} ${talk.doubtStatus}`
				: isFinding
					? 'finding'
					: talk.doubtStatus === 'failed'
						? 'failed'
						: talk.doubtStatus === undefined
							? talk.seconds === undefined
								? ''
								: 'new'
							: talk.isNoteOutdated && isAnyChecked
								? 'done'
								: fixed > 0
									? 'fixed'
									: '';
		// 押したボタンが、更新のたびに作り直されないようにする
		const shown = `${state} ${fixed}`;
		if (shown === this.shown) return;
		this.shown = shown;
		this.node.hidden = state === '';
		this.node.classList.toggle('left', count > 0);
		this.node.replaceChildren(...this.#bar(state, count));
		if (fixed > 0 && state !== '' && state !== 'finding') {
			const open = element(
				'button',
				{ type: 'button', className: 'plain' },
				`自動で直した${fixed}件を見る`,
			);
			open.addEventListener('click', () => this.options.showFixes());
			this.node.append(open);
		}
	}

	/** @param {string} state @param {number} count @returns {Node[]} */
	#bar(state, count) {
		const text = (/** @type {string} */ title, /** @type {string} */ detail) =>
			element('p', {}, title, element('small', {}, detail));
		const button = (/** @type {string} */ label, /** @type {() => Promise<void>} */ action) =>
			actionButton(label, action, 'pill');
		const find = () => api.findDoubts(this.talkId);
		switch (state) {
			case '':
				return [];
			case 'finding':
				return [loading('怪しい所を探しています。終わると、直す候補がここに出ます')];
			case 'failed':
				return [
					text('怪しい所を探せませんでした', '文字起こしはそのまま残っています'),
					button('もう一度探す', find),
				];
			case 'new':
				return [
					text(
						'聞き取りが怪しい所',
						'誤っていそうな語句をClaudeが探します。確実なものは直し、迷うものは候補を出します',
					),
					button('怪しい所を探す', find),
				];
			case 'fixed':
				return [text('聞き取りの誤りを、自動で直しました', '違っていれば、1つずつでも戻せます')];
			case 'done':
				return [
					text('残っている怪しい所はありません', '直した文は、作り直すとノートに入ります'),
					button('ノートを作り直す', async () => {
						await api.retry(this.talkId, true);
						this.toast.show('ノートの順番待ちに入れました');
					}),
				];
			default:
				return [
					text(
						`怪しい所 残り${count}件`,
						state.endsWith('done')
							? '印の付いた語句を押すか、順に確かめます'
							: state.endsWith('failed')
								? '探し直せませんでした。前の候補が残っています'
								: '探し直しています。終わると、残りの候補が入れ替わります',
					),
					button(this.current === null ? '順に確かめる' : '次へ', async () => {
						const list = this.#places();
						const now = list.find(({ doubt }) => doubt.id === this.current);
						this.#move(now ? nextPhrase(list, now.doubt.phrase) : list[0]);
					}),
				];
		}
	}

	// MARK: 1つの所

	/** 印の付いた語句を押した。 @param {number} id */
	select(id) {
		const before = this.current;
		this.current = id;
		this.panel = null;
		for (const { segment, doubt } of this.#places()) {
			if (doubt.id === id || doubt.id === before) this.view?.refresh(segment.id);
		}
		this.draw();
	}

	#close() {
		const segments = this.view?.segments() ?? [];
		const now = segments.find(({ doubts }) => doubts.some((doubt) => doubt.id === this.current));
		this.current = null;
		this.panel = null;
		if (now) this.view?.refresh(now.id);
		this.view?.released();
		this.draw();
	}

	/** まだ確かめていない語句の、それぞれ最初の所。 */
	left() {
		return phrases(this.#places());
	}

	/** この所を開いて、候補を出す。 @param {Place} place */
	open(place) {
		this.#move(place);
	}

	/** @param {Place | undefined} place */
	#move(place) {
		this.#close();
		if (!place) return;
		this.options.showOriginal();
		this.select(place.doubt.id);
		this.view?.scrollTo(place.segment.id);
	}

	/** この文の下に出す候補。確かめている所でなければnull。 @param {import("../api.js").Segment} segment */
	body(segment) {
		const doubt = segment.doubts.find((item) => item.id === this.current);
		if (!doubt || doubt.isChecked || occurrences(segment.text ?? '', doubt.phrase).length === 0) {
			return null;
		}
		if (this.panel?.id !== doubt.id) this.panel = this.#makePanel(segment.id, doubt);
		const count = this.#places().filter((place) => place.doubt.phrase === doubt.phrase).length;
		this.panel.count.data = `同じ語句の${count}か所をまとめて直す`;
		this.panel.all.hidden = count < 2;
		return this.panel.node;
	}

	/** @param {number} segmentId @param {import("../api.js").Doubt} doubt */
	#makePanel(segmentId, doubt) {
		const all = element('input', { type: 'checkbox', checked: true });
		// 1つの講演にしか出ない語で用語が増えないように、足すかは本人が選ぶ
		const term = element('input', { type: 'checkbox' });
		const targets = () =>
			this.#places().filter((place) =>
				all.checked ? place.doubt.phrase === doubt.phrase : place.doubt.id === doubt.id,
			);
		const choose = (/** @type {string} */ value) =>
			this.#fix(segmentId, doubt.phrase, singleLine(value), targets(), term.checked);

		const own = element('button', { type: 'button' }, '自分で書く');
		own.addEventListener('click', () => {
			const input = element('input', {
				value: doubt.phrase,
				maxLength: 200,
				autocomplete: 'off',
				'aria-label': '正しい語句',
			});
			const submit = element('button', { type: 'submit', className: 'first' }, '直す');
			const form = element('form', {}, input, submit);
			form.addEventListener('submit', (event) => {
				event.preventDefault();
				if (input.value.trim() !== '') run(submit, () => choose(input.value));
			});
			own.replaceWith(form);
			input.select();
		});

		const { play } = this.options;
		const listen = element('button', { type: 'button', className: 'plain' }, '音を聞く');
		listen.addEventListener('click', () => {
			const segment = this.view?.segment(segmentId);
			if (segment) play?.(segment.position);
		});
		const close = element('button', { type: 'button', className: 'plain' }, '閉じる');
		close.addEventListener('click', () => this.#close());

		const choosePlaces = element(
			'button',
			{ type: 'button', className: 'plain' },
			'直す所を見て選ぶ',
		);
		choosePlaces.addEventListener('click', () =>
			this.options.replace(doubt.phrase, doubt.candidates[0] ?? ''),
		);

		const count = document.createTextNode('');
		const allLabel = element('label', {}, all, count);
		const node = element(
			'div',
			{ className: 'review', role: 'group', 'aria-label': `「${doubt.phrase}」を確かめる` },
			element('p', { className: 'reason' }, `「${doubt.phrase}」: ${doubt.reason}`),
			element(
				'div',
				{ className: 'review-choices' },
				...doubt.candidates.map((value, index) =>
					actionButton(value, () => choose(value), index === 0 ? 'first' : ''),
				),
				own,
			),
			element(
				'div',
				{ className: 'review-options' },
				allLabel,
				element('label', {}, term, '用語リストにも足す'),
				choosePlaces,
			),
			element(
				'div',
				{ className: 'review-foot' },
				play ? listen : null,
				actionButton('このままでよい', () => this.#keep(segmentId, targets()), 'plain'),
				close,
			),
		);
		return { id: doubt.id, node, count, all: allLabel };
	}

	// MARK: 保存

	/**
	 * @param {number} segmentId @param {string} phrase @param {string} value
	 * @param {Place[]} targets @param {boolean} isTerm
	 */
	async #fix(segmentId, phrase, value, targets, isTerm) {
		if (value === phrase) {
			await this.#keep(segmentId, targets);
			return;
		}
		const changes = targets.map(({ segment }) => {
			const base = segment.text ?? '';
			return { before: segment, base, text: normalize(replacePhrase(base, phrase, value)) };
		});
		const ids = targets.map(({ doubt }) => doubt.id);
		await api.changeSegments(this.talkId, {
			edits: changes.map(({ before, base, text }) => ({ id: before.id, text, base })),
			checked: ids,
			reopened: [],
		});
		for (const { before, text } of changes) {
			this.view?.put(this.#checked(edited(before, text), ids, true));
		}
		// 文はもう直っているので、用語に足せなくても先へ進む
		const term = isTerm ? await addTerm(phrase, value).catch(() => null) : undefined;
		const note =
			term === undefined
				? ''
				: term === null
					? '。用語には足せませんでした'
					: '。用語にも足しました';
		this.toast.show(`${changes.length}か所を「${value}」に直しました${note}`, async () => {
			await api.changeSegments(this.talkId, {
				edits: changes.map(({ before, text }) => ({
					id: before.id,
					text: textBefore(before),
					base: text,
				})),
				checked: [],
				reopened: ids,
			});
			if (term?.isNew) await api.deleteTerm(term.id);
			this.#putBack(changes.map(({ before }) => before));
		});
		this.#advance(segmentId);
	}

	/** @param {number} segmentId @param {Place[]} targets */
	async #keep(segmentId, targets) {
		const ids = targets.map(({ doubt }) => doubt.id);
		await api.changeSegments(this.talkId, { edits: [], checked: ids, reopened: [] });
		for (const { segment } of targets) this.view?.put(this.#checked(segment, ids, true));
		this.toast.show('このままにしました', async () => {
			await api.changeSegments(this.talkId, { edits: [], checked: [], reopened: ids });
			this.#putBack(targets.map(({ segment }) => segment));
		});
		this.#advance(segmentId);
	}

	/** @param {import("../api.js").Segment} segment @param {number[]} ids @param {boolean} isChecked */
	#checked(segment, ids, isChecked) {
		return {
			...segment,
			doubts: segment.doubts.map((doubt) =>
				ids.includes(doubt.id) ? { ...doubt, isChecked } : doubt,
			),
		};
	}

	/** @param {import("../api.js").Segment[]} segments */
	#putBack(segments) {
		for (const segment of segments) this.view?.put(segment);
		this.draw();
	}

	/** 直した所の次へ進む。 @param {number} segmentId */
	#advance(segmentId) {
		const position = this.view?.segment(segmentId)?.position ?? 0;
		this.#move(placeFrom(this.#places(), position));
	}
}

/** 同じ用語があれば、足さずにそれを使う。 @param {string} heard @param {string} written */
async function addTerm(heard, written) {
	const known = (await api.terms()).find(
		(term) => term.heard === heard && term.written === written,
	);
	if (known) return { id: known.id, isNew: false };
	const { id } = await api.createTerm({ heard, written, note: '' });
	return { id, isNew: true };
}
