import { api } from '../api.js';
import {
	actionForm,
	closeButton,
	confirmSheet,
	element,
	openSheet,
	sheetActions,
	submitButton,
} from '../dom.js';
import { dateTime } from '../lib/format.js';
import { deleteMessage } from '../lib/talks.js';

/** @typedef {import("../api.js").Talk} Talk */

/**
 * 確かめてから講演を消す。
 * @param {Talk[]} talks @param {(ids: number[]) => void} onDeleted
 */
export function confirmDelete(talks, onDeleted) {
	const { title, message } = deleteMessage(talks);
	confirmSheet(title, message, { yes: '削除する', no: '残す', className: 'bad' }, async () => {
		const ids = talks.map((talk) => talk.id);
		await api.deleteTalks(ids);
		onDeleted(ids);
	});
}

/** 消す講演を選ぶ。 @param {Talk[]} talks @param {(ids: number[]) => void} onDeleted */
export function openDelete(talks, onDeleted) {
	// 録音中の講演は消せない
	const ended = talks.filter((talk) => talk.seconds !== undefined);
	const submit = submitButton('', 'main bad');
	const all = element('input', { type: 'checkbox' });
	const boxes = ended.map((talk) => element('input', { type: 'checkbox', value: String(talk.id) }));
	const chosen = () => ended.filter((_, index) => boxes[index].checked);

	function show() {
		const count = chosen().length;
		submit.disabled = count === 0;
		submit.textContent = count === 0 ? '選んだ講演を削除' : `選んだ${count}件を削除`;
		all.checked = count > 0 && count === ended.length;
		all.indeterminate = count > 0 && count < ended.length;
	}
	for (const box of boxes) box.addEventListener('change', show);
	all.addEventListener('change', () => {
		for (const box of boxes) box.checked = all.checked;
		show();
	});
	show();

	const dialog = openSheet(
		'削除する講演を選ぶ',
		{},
		actionForm(
			async () =>
				confirmDelete(chosen(), (ids) => {
					dialog.close();
					onDeleted(ids);
				}),
			element('label', { className: 'choice' }, all, element('strong', {}, 'すべて選ぶ')),
			element(
				'div',
				{ className: 'choices' },
				...ended.map((talk, index) =>
					element(
						'label',
						{ className: 'choice' },
						boxes[index],
						element(
							'span',
							{},
							element('strong', {}, talk.displayName),
							element('span', { className: 'hint' }, dateTime(talk.startedAt)),
						),
					),
				),
			),
			sheetActions(submit, closeButton('戻る')),
		),
	);
}
