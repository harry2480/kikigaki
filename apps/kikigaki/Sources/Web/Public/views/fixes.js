import { api } from '../api.js';
import {
	actionButton,
	closeButton,
	confirmSheet,
	element,
	openSheet,
	sheetActions,
} from '../dom.js';
import { fixes } from '../lib/doubts.js';
import { time } from '../lib/format.js';
import { excerpt } from '../lib/replace.js';

/** @typedef {import("../lib/doubts.js").Fix} Fix */

/**
 * 自動で直した所を語句ごとに並べ、1つずつでも、まとめてでも戻せるようにする。
 * @param {number} talkId
 * @param {{segments: () => import("../api.js").Segment[], reload: () => Promise<void>,
 *   show: (segmentId: number) => void, toast: import("../toast.js").Toast}} options
 *   `show` は、原文のその文へ移る
 */
export function openFixes(talkId, { segments, reload, show, toast }) {
	/** 開いている語句。戻した後に描き直しても、開いたままにする。 @type {Set<string>} */
	const opened = new Set();
	const list = element('div', { className: 'fixes' });
	const count = element('p', { role: 'status' });
	const all = actionButton('すべて戻す', async () => {
		const found = fixes(segments()).flatMap((fix) => fix.places);
		confirmSheet(
			'自動の直しをすべて戻しますか',
			`${found.length}か所を直す前に戻し、確かめる所に入れます。この講演では、戻した語句をもう自動では直しません。`,
			{ yes: 'すべて戻す', no: 'やめる' },
			() => undo(found.map(({ id }) => id)),
		);
	});

	/** @param {number[]} ids */
	async function undo(ids) {
		const { undone } = await api.undoFixes(talkId, ids);
		await reload();
		const kept = ids.length - undone;
		toast.show(
			(undone > 0 ? `${undone}か所を、確かめる所に戻しました。` : '') +
				(kept > 0 ? `${kept}か所は、後から文が直されているので、そのままです。` : ''),
		);
		if (fixes(segments()).length === 0) dialog.close();
		else draw();
	}

	/** @param {Fix} fix */
	function row({ phrase, value, reason, places }) {
		const key = `${phrase}\n${value}`;
		const details = element(
			'details',
			{ open: opened.has(key) },
			element(
				'summary',
				{},
				element('span', {}, element('del', {}, phrase), ' → ', element('ins', {}, value)),
				element('span', { className: 'hint' }, `${places.length}か所`),
			),
			element('p', { className: 'hint' }, reason),
			places.length > 1
				? actionButton(
						`この語句の${places.length}か所を戻す`,
						() => undo(places.map(({ id }) => id)),
						'plain',
					)
				: null,
			element(
				'ul',
				{},
				...places.map(({ id, segment, at }) => {
					const { before, after } = excerpt(segment.text ?? '', at, value.length);
					const label = time(segment.at);
					const jump = element(
						'button',
						{ type: 'button', className: 'plain', 'aria-label': `${label}の文へ移る` },
						label,
					);
					jump.addEventListener('click', () => {
						dialog.close();
						show(segment.id);
					});
					const back = actionButton('戻す', () => undo([id]), 'plain');
					back.setAttribute('aria-label', `${label}の「${value}」を「${phrase}」に戻す`);
					return element(
						'li',
						{},
						jump,
						element('span', {}, before, element('ins', {}, value), after),
						back,
					);
				}),
			),
		);
		details.addEventListener('toggle', () => {
			if (details.open) opened.add(key);
			else opened.delete(key);
		});
		return details;
	}

	function draw() {
		const found = fixes(segments());
		const total = found.reduce((sum, { places }) => sum + places.length, 0);
		count.textContent = `${found.length}種類、${total}か所を直しました。押すと、直した文が並びます。`;
		list.replaceChildren(...found.map(row));
	}

	const dialog = openSheet(
		'自動で直した所',
		{ className: 'fixing' },
		count,
		list,
		sheetActions(all, closeButton('閉じる')),
	);
	draw();
}
