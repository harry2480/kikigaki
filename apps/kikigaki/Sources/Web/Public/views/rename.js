import { api } from '../api.js';
import {
	actionForm,
	closeButton,
	element,
	openSheet,
	selectField,
	submitButton,
	textField,
} from '../dom.js';

/**
 * 名前と言語の変更。
 * @param {import("../api.js").Talk} talk @param {import("../api.js").State} state
 * @param {() => Promise<void>} saved
 */
export function openRename(talk, state, saved) {
	const dialog = openSheet(
		'名前と言語の変更',
		{ className: 'compact' },
		actionForm(
			async ({ name, language }) => {
				await api.rename(talk.id, { name, language });
				dialog.close();
				await saved();
			},
			textField('講演名', 'name', talk.name),
			selectField('言語', 'language', state.languages, talk.language),
			element('p', {}, '変えても、できているノートは作り直しません。'),
			element(
				'div',
				{ className: 'sheet-actions' },
				submitButton('保存する', 'main'),
				closeButton('戻る'),
			),
		),
	);
}
