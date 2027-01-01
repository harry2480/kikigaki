import { api } from '../api.js';
import {
	actionButton,
	actionForm,
	closeButton,
	confirmSheet,
	element,
	openSheet,
	sheetActions,
	showError,
	submitButton,
	textField,
	wide,
} from '../dom.js';
import { setIcon } from '../icons.js';
import { loadFailed, loading } from '../progress-view.js';

const ABOUT = '翻訳とノートの表記をそろえます。文字起こしの原文には反映されません。';

/** 見出しの代わりに、欄の中へ名前を出す入力欄。 @param {string} label @param {string} name @param {string} [value] */
const rowField = (label, name, value = '') =>
	element('input', {
		name,
		value,
		placeholder: label,
		'aria-label': label,
		maxLength: 200,
		autocomplete: 'off',
	});

/** 用語の一覧。 @returns {import("../main.js").View} */
export function termsView() {
	const list = element(
		'ul',
		{ className: 'term-rows' },
		element('li', { className: 'empty' }, loading('用語を読み込んでいます')),
	);
	const undo = element('div', { className: 'undo', role: 'status', hidden: true });
	const rowForm = element('div', { className: 'term-form wide-only' });
	let isClosed = false;
	/** 一覧の上の行で変えている用語。 @type {number | undefined} */
	let editing;

	/** @param {import("../api.js").Term | undefined} term @param {() => void} saved @param {...Node} children */
	const form = (term, saved, ...children) =>
		actionForm(
			async ({ heard, written, note }) => {
				const input = { heard, written, note };
				if (term) await api.updateTerm(term.id, input);
				else await api.createTerm(input);
				saved();
				await load();
			},
			...children,
		);

	/** 広い画面では一覧の上の行、狭い画面ではシートで入力する。 @param {import("../api.js").Term} [term] */
	function edit(term) {
		if (wide.matches) {
			showRow(term);
			rowForm.querySelector('input')?.focus();
			return;
		}
		const dialog = openSheet(
			'用語の登録',
			{},
			form(
				term,
				() => dialog.close(),
				textField('聞こえ方（空欄なら書き方と同じ）', 'heard', term?.heard),
				textField('正しい書き方', 'written', term?.written),
				textField('説明（空欄でもよい）', 'note', term?.note),
				sheetActions(submitButton('保存する', 'main'), closeButton('戻る')),
			),
		);
	}

	/** @param {import("../api.js").Term} [term] */
	function showRow(term) {
		editing = term?.id;
		const cancel = element('button', { type: 'button', className: 'text' }, 'やめる');
		cancel.addEventListener('click', () => showRow());
		rowForm.replaceChildren(
			form(
				term,
				() => showRow(),
				rowField('聞こえ方', 'heard', term?.heard),
				rowField('正しい書き方', 'written', term?.written),
				rowField('説明', 'note', term?.note),
				element(
					'div',
					{ className: 'term-actions' },
					submitButton(term ? '保存する' : '追加する', 'main'),
					term ? cancel : null,
				),
			),
		);
	}

	/** @param {import("../api.js").Term} term */
	async function remove(term) {
		confirmSheet(
			`「${term.written}」を削除しますか`,
			'用語の一覧から消します。作成済みの訳とノートは変わりません。',
			{ yes: '削除する', no: '残す', className: 'bad' },
			() => removeNow(term),
		);
	}

	/** @param {import("../api.js").Term} term */
	async function removeNow(term) {
		await api.deleteTerm(term.id);
		if (editing === term.id) showRow();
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
						setIcon(
							actionButton('', async () => edit(term)),
							'edit',
							`「${term.written}」を変更`,
						),
						setIcon(
							actionButton('', () => remove(term), 'text bad'),
							'trash',
							`「${term.written}」を削除`,
						),
					),
				),
			),
		);
		if (terms.length === 0) {
			list.append(element('li', { className: 'empty' }, 'まだ用語がありません'));
		}
	}

	showRow();
	/** @returns {Promise<void>} */
	const reload = () =>
		load().catch((error) => {
			if (isClosed) return;
			showError(error.message);
			list.replaceChildren(element('li', { className: 'empty' }, loadFailed(reload)));
		});
	reload();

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
					element('p', { className: 'about' }, ABOUT),
					actionButton('用語を追加する', async () => edit(), 'text add narrow'),
					rowForm,
					list,
				),
				undo,
			),
		),
		close: () => {
			isClosed = true;
		},
	};
}
