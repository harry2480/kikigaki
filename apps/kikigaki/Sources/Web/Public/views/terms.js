import { api } from '../api.js';
import {
	actionButton,
	actionForm,
	closeButton,
	element,
	openSheet,
	showError,
	submitButton,
	textField,
	wide,
} from '../dom.js';

const ABOUT = '翻訳とノートの表記をそろえます。文字起こしの原文には反映されません。';

/** 用語の一覧。 @returns {import("../main.js").View} */
export function termsView() {
	const list = element('ul', { className: 'term-rows' });
	const undo = element('div', { className: 'undo', role: 'status', hidden: true });
	const sideForm = element('div', { className: 'side-form' });
	let isClosed = false;
	/** 右のフォームで変えている用語。 @type {number | undefined} */
	let editing;

	/** @param {import("../api.js").Term | undefined} term @param {() => void} saved @param {...Node} buttons */
	const form = (term, saved, ...buttons) =>
		actionForm(
			async ({ heard, written, note }) => {
				const input = { heard, written, note };
				if (term) await api.updateTerm(term.id, input);
				else await api.createTerm(input);
				saved();
				await load();
			},
			textField('聞こえ方（空欄なら書き方と同じ）', 'heard', term?.heard),
			textField('正しい書き方', 'written', term?.written),
			textField('説明（空欄でもよい）', 'note', term?.note),
			element('div', { className: 'sheet-actions' }, ...buttons),
		);

	/** 広い画面では右のフォーム、狭い画面ではシートで入力する。 @param {import("../api.js").Term} [term] */
	function edit(term) {
		if (wide.matches) {
			showSide(term);
			sideForm.querySelector('input')?.focus();
			return;
		}
		const dialog = openSheet(
			'用語の登録',
			{},
			form(term, () => dialog.close(), submitButton('保存する', 'main'), closeButton('戻る')),
		);
	}

	/** @param {import("../api.js").Term} [term] */
	function showSide(term) {
		editing = term?.id;
		const clear = element('button', { type: 'button', className: 'text muted' }, '入力を消す');
		clear.addEventListener('click', () => showSide());
		sideForm.replaceChildren(
			element('h2', {}, term ? '用語を変更' : '用語を追加'),
			form(term, () => showSide(), submitButton('保存する'), clear),
		);
	}

	/** @param {import("../api.js").Term} term */
	async function remove(term) {
		await api.deleteTerm(term.id);
		if (editing === term.id) showSide();
		undo.replaceChildren(
			element('span', {}, '用語を削除しました'),
			actionButton('元に戻す', async () => {
				await api.createTerm({ heard: term.heard, written: term.written, note: term.note });
				undo.hidden = true;
				await load();
			}),
		);
		undo.hidden = false;
		await load();
	}

	/** @param {string} label @param {Node | string} value */
	const cell = (label, value) =>
		element('span', {}, element('span', { className: 'label' }, label), value);

	async function load() {
		const terms = await api.terms();
		if (isClosed) return;
		list.replaceChildren(
			...terms.map((term) =>
				element(
					'li',
					{},
					cell('聞こえ方', term.heard),
					cell('書き方', element('strong', {}, term.written)),
					cell('説明', term.note),
					element(
						'span',
						{ className: 'term-actions' },
						actionButton('変更', async () => edit(term)),
						actionButton('削除', () => remove(term), 'text bad'),
					),
				),
			),
		);
		if (terms.length === 0) {
			list.append(element('li', { className: 'empty' }, 'まだ用語がありません'));
		}
	}

	showSide();
	load().catch((error) => {
		if (!isClosed) showError(error.message);
	});

	return {
		node: element(
			'div',
			{ className: 'page terms' },
			element(
				'div',
				{ className: 'page-main' },
				element('h1', { className: 'page-head' }, '用語'),
				element(
					'div',
					{ className: 'page-scroll' },
					element(
						'div',
						{ className: 'narrow' },
						element('p', { className: 'about' }, ABOUT),
						actionButton('用語を追加する', async () => edit(), 'text add'),
					),
					element(
						'div',
						{ className: 'term-heads', 'aria-hidden': 'true' },
						...['聞こえ方', '正しい書き方', '説明', '操作'].map((label) =>
							element('span', {}, label),
						),
					),
					list,
				),
				undo,
			),
			element(
				'aside',
				{ className: 'page-side', 'aria-label': '用語の登録' },
				sideForm,
				element('p', { className: 'hint side-foot' }, ABOUT),
			),
		),
		close: () => {
			isClosed = true;
		},
	};
}
