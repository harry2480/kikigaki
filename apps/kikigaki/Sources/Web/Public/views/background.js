import { api } from '../api.js';
import { actionButton, element } from '../dom.js';
import { resultText } from '../lib/imports.js';
import { preparationBar } from '../progress-view.js';

/** @typedef {import("../api.js").Import} Import */

/** 受け取り終えるまでは、やめられる。 */
const STOPPABLE = ['queued', 'waiting', 'downloading'];

/** 裏で進めている取り込みと、その結果。1つを1行に出す。 */
export function backgroundImports() {
	const node = element('div', { className: 'imports' });
	/** @type {Map<number, ReturnType<typeof importRow>>} */
	const rows = new Map();
	return {
		node,
		/** @param {Import[]} imports @param {(talkId: number) => boolean} isListed 消した講演へは案内しない */
		show(imports, isListed) {
			const shown = imports.filter(({ talkId }) => talkId === undefined || isListed(talkId));
			for (const [id, row] of rows) {
				if (shown.some((item) => item.id === id)) continue;
				row.node.remove();
				rows.delete(id);
			}
			for (const item of shown) {
				let row = rows.get(item.id);
				if (!row) {
					row = importRow(item.id);
					rows.set(item.id, row);
					node.append(row.node);
				}
				row.show(item);
			}
			node.hidden = shown.length === 0;
		},
	};
}

/** @param {number} id */
function importRow(id) {
	const title = element('strong');
	const bar = preparationBar();
	const result = element('p', { className: 'status', role: 'status', hidden: true });
	const stop = actionButton('やめる', () => api.cancelVideo(id));
	const close = actionButton('閉じる', () => api.cancelVideo(id));
	let shown = '';
	return {
		node: element('div', { className: 'import' }, title, bar.node, result, stop, close),
		/** @param {Import} item */
		show(item) {
			const { preparation, talkId, problem } = item;
			title.textContent = item.title;
			title.hidden = !preparation;
			bar.node.hidden = !preparation;
			if (preparation) bar.show(preparation.step, preparation.percent);
			stop.hidden = !preparation || !STOPPABLE.includes(preparation.step);
			stop.setAttribute('aria-label', `「${item.title}」の取り込みをやめる`);
			close.hidden = problem === undefined;
			result.hidden = preparation !== undefined && !item.isResuming;
			result.classList.toggle('bad', problem !== undefined);
			// 読み上げを繰り返さないよう、変わったときだけ描き直す
			const text = resultText(item);
			if (text === shown) return;
			shown = text;
			result.replaceChildren(
				talkId === undefined ? text : element('a', { href: `#/talks/${talkId}` }, text),
			);
		},
	};
}
