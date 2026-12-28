import { api } from '../api.js';
import { actionButton, actionForm, element, showError, textField } from '../dom.js';

/** 用語の一覧。 @returns {import("../main.js").View} */
export function termsView() {
	const list = element('ul', { className: 'list' });

	/** @param {Record<string, string>} data */
	const input = (data) => ({ heard: data.heard, written: data.written, note: data.note });

	/** @param {import("../api.js").Term} [term] */
	const fields = (term) => [
		textField('正しい書き方', 'written', term?.written),
		textField('聞こえ方 (空なら書き方と同じ)', 'heard', term?.heard),
		textField('説明 (空でもよい)', 'note', term?.note),
	];

	async function load() {
		const terms = await api.terms();
		list.replaceChildren(
			...terms.map((term) =>
				element(
					'li',
					{},
					element('strong', {}, term.written),
					element(
						'div',
						{ className: 'muted' },
						[`聞こえ方: ${term.heard}`, term.note].filter(Boolean).join(' / '),
					),
					element(
						'details',
						{},
						element('summary', {}, '変更と削除'),
						actionForm(
							'変更する',
							async (data) => {
								await api.updateTerm(term.id, input(data));
								await load();
							},
							...fields(term),
						),
						actionButton(
							'削除する',
							async () => {
								if (!confirm(`「${term.written}」を削除しますか。`)) return;
								await api.deleteTerm(term.id);
								await load();
							},
							'danger',
						),
					),
				),
			),
		);
		if (terms.length === 0) list.append(element('li', {}, 'まだ用語がありません'));
	}

	const form = actionForm(
		'追加する',
		async (data) => {
			await api.createTerm(input(data));
			form.reset();
			await load();
		},
		...fields(),
	);
	load().catch((error) => showError(error.message));

	return {
		node: element(
			'div',
			{},
			element('h1', {}, '用語'),
			element(
				'p',
				{ className: 'muted' },
				'登壇者や製品の書き方を、翻訳とノートでそろえます。文字起こしの原文は変わりません。',
			),
			form,
			element('h2', {}, '登録した用語'),
			list,
		),
	};
}
