import { element } from './dom.js';
import { soundAt } from './lib/listen.js';
import { halves } from './lib/split.js';

/**
 * 選んだ所。`offset` は文の何文字目から選んだか。訳を選んだときは、語句が空になる。
 * @typedef {{segment: import("./api.js").Segment, offset: number, length: number, phrase: string}} Picked
 */

/** 文字を選んだときに、選んだ所のそばに出す操作。 */
export class SelectionBar {
	/**
	 * @param {(range: Range) => Picked | null} locate 選んだ所が文の中でなければnullを返す
	 * @param {{play?: (position: number) => void, replace: (phrase: string) => void,
	 *   question: (range: Range) => string, ask: (question: string) => void,
	 *   split: (segment: import("./api.js").Segment, offset: number) => void, canSplit: () => boolean,
	 *   reassign: (segment: import("./api.js").Segment) => void, canReassign: () => boolean}} options
	 *   `question` は、選んだ所についての質問を返す。質問できない所なら空を返す。
	 *   `split` は選んだ所の前で文を分け、`reassign` は文の話者を替える
	 */
	constructor(locate, { play, replace, question, ask, split, canSplit, reassign, canReassign }) {
		this.locate = locate;
		this.canPlay = play !== undefined;
		this.question = question;
		this.asking = '';
		/** @type {Picked | null} */
		this.picked = null;
		this.isPressing = false;
		this.timer = 0;
		this.listen = button('音を聞く', () => {
			if (!this.picked) return;
			const { segment, offset, length } = this.picked;
			play?.(soundAt(segment, offset, length));
		});
		this.replace = button('置き換える', () => {
			const { phrase } = this.picked ?? {};
			getSelection()?.removeAllRanges();
			if (phrase) replace(phrase);
		});
		this.ask = button('AIに質問', () => {
			const text = this.asking;
			getSelection()?.removeAllRanges();
			this.node.hidden = true;
			if (text) ask(text);
		});
		this.canSplit = canSplit;
		this.canReassign = canReassign;
		this.split = button('ここで分ける', () =>
			this.#finish((picked) => split(picked.segment, picked.offset)),
		);
		this.reassign = button('話者を替える', () => this.#finish(({ segment }) => reassign(segment)));
		this.node = element(
			'div',
			{ className: 'selection-bar', role: 'group', 'aria-label': '選んだ所の操作', hidden: true },
			this.ask,
			this.listen,
			this.replace,
			this.split,
			this.reassign,
		);
		this.closing = new AbortController();
		const { signal } = this.closing;
		document.addEventListener('selectionchange', () => this.#later(), { signal });
		// 選んでいる途中では出さない
		document.addEventListener(
			'pointerdown',
			(event) => {
				this.isPressing = !this.node.contains(/** @type {Node} */ (event.target));
			},
			{ signal, capture: true },
		);
		for (const name of ['pointerup', 'pointercancel']) {
			document.addEventListener(
				name,
				() => {
					this.isPressing = false;
					this.#later();
				},
				{ signal, capture: true },
			);
		}
		document.addEventListener('scroll', () => this.#place(), {
			signal,
			capture: true,
			passive: true,
		});
	}

	/** 選択を外して、選んでいた所に操作をする。 @param {(picked: Picked) => void} action */
	#finish(action) {
		const { picked } = this;
		getSelection()?.removeAllRanges();
		this.node.hidden = true;
		if (picked) action(picked);
	}

	#later() {
		clearTimeout(this.timer);
		this.timer = setTimeout(() => this.#show(), 150);
	}

	/** @returns {Range | null} */
	#range() {
		const selection = getSelection();
		return selection?.rangeCount && !selection.isCollapsed ? selection.getRangeAt(0) : null;
	}

	#show() {
		if (this.isPressing) return;
		const range = this.#range();
		this.picked = range && this.locate(range);
		const phrase = this.picked?.phrase ?? '';
		this.replace.hidden = phrase === '' || phrase.length > 200;
		this.listen.hidden = !this.canPlay || !this.picked;
		this.asking = range ? this.question(range) : '';
		this.ask.hidden = this.asking === '';
		const { picked } = this;
		this.split.hidden =
			!picked || !this.canSplit() || !halves(picked.segment.text ?? '', picked.offset);
		this.reassign.hidden = !picked || !this.canReassign();
		this.node.hidden = [this.ask, this.listen, this.replace, this.split, this.reassign].every(
			({ hidden }) => hidden,
		);
		this.#place();
	}

	/** 選んだ所のすぐ下に置く。下に入らなければ上に置く。 */
	#place() {
		const range = this.node.hidden ? null : this.#range();
		if (!range) return;
		const rects = range.getClientRects();
		const first = rects[0];
		const last = rects[rects.length - 1];
		if (!first) return;
		const { offsetWidth: width, offsetHeight: height } = this.node;
		const below = last.bottom + 8;
		const top = below + height + 8 > innerHeight ? first.top - height - 8 : below;
		const left = Math.min(Math.max(8, last.right - width), innerWidth - width - 8);
		this.node.style.transform = `translate(${left}px, ${top}px)`;
	}

	close() {
		clearTimeout(this.timer);
		this.closing.abort();
		this.node.hidden = true;
	}
}

/** 押しても選択が外れないボタン。 @param {string} label @param {() => void} action */
function button(label, action) {
	const node = element('button', { type: 'button' }, label);
	node.addEventListener('mousedown', (event) => event.preventDefault());
	node.addEventListener('click', action);
	return node;
}
