import { element } from '../dom.js';
import { minutes, spokenLength, turns } from '../lib/timeline.js';

/** 話者の色の数。色は style.css で決め、足りなければ初めの色から使い直す。 */
const COLORS = 6;
/** 区切りがこれより多いと、隙間を空けずに詰める。狭い画面でも終わりまで入れるため。 */
const DENSE = 40;

/**
 * 発言の流れ。話した人ごとに色分けした帯と、発言の一覧。話者を付けていない講演では出さない。
 * @param {(segmentId: number) => void} pick 押した発言へ移る
 */
export function timelineView(pick) {
	const bar = element('div', { className: 'timeline-bar' });
	const axis = element('div', { className: 'timeline-axis', 'aria-hidden': 'true' });
	const list = element('ol', { className: 'timeline-list' });
	const more = element('button', { type: 'button', className: 'plain timeline-more' });
	const node = element(
		'section',
		{ className: 'timeline', hidden: true, 'aria-label': '発言の流れ' },
		element('h2', {}, '発言の流れ'),
		bar,
		axis,
		list,
		more,
	);
	let isOpen = false;
	/** 今出している中身。同じなら作り直さず、一覧を送った位置を保つ。 */
	let shown = '';

	function fold() {
		node.classList.toggle('open', isOpen);
		more.setAttribute('aria-expanded', String(isOpen));
		more.textContent = isOpen ? '閉じる' : `発言の一覧を表示（${list.children.length}件）`;
	}
	more.addEventListener('click', () => {
		isOpen = !isOpen;
		fold();
	});

	return {
		node,
		/** @param {import("../api.js").Talk} talk @param {import("../api.js").Segment[]} segments */
		show({ speakers, ...talk }, segments) {
			const items = speakers.length === 0 ? [] : turns(talk, segments);
			node.hidden = items.length === 0;
			const latest = JSON.stringify([speakers, items]);
			if (latest === shown) return;
			shown = latest;

			const rows = items.map(({ speaker, segmentId, start, length }) => {
				const index = speakers.findIndex(({ number }) => number === speaker);
				const name = speakers[index]?.displayName ?? '不明';
				const color = index < 0 ? 'unknown' : String(index % COLORS);
				const block = element(
					'button',
					{ type: 'button', title: `${name} ${spokenLength(length)}`, dataset: { color } },
					element('span', {}, name),
				);
				block.setAttribute('aria-label', `${name}の発言へ`);
				// キーボードでは、同じ所へ移れる下の一覧を使う
				block.tabIndex = -1;
				block.style.flexGrow = String(length);
				const row = element(
					'button',
					{ type: 'button' },
					element('span', { className: 'from' }, minutes(start)),
					element('i', { dataset: { color } }),
					element('b', {}, name),
					element('span', {}, spokenLength(length)),
				);
				for (const button of [block, row]) button.addEventListener('click', () => pick(segmentId));
				return { block, row };
			});
			bar.classList.toggle('dense', items.length > DENSE);
			bar.replaceChildren(...rows.map(({ block }) => block));
			list.replaceChildren(...rows.map(({ row }) => element('li', {}, row)));
			const end = items.reduce((sum, { length }) => sum + length, 0);
			axis.replaceChildren(
				...[0, 1, 2, 3, 4].map((part) => element('span', {}, minutes((end * part) / 4))),
			);
			fold();
		},
	};
}
