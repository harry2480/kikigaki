import { api } from '../api.js';
import {
	actionForm,
	closeButton,
	element,
	openSheet,
	sheetActions,
	submitButton,
	textField,
} from '../dom.js';

/**
 * 話者の名前の変更。
 * @param {number} talkId @param {import("../api.js").Speaker} speaker
 * @param {() => Promise<void>} saved
 */
export function openSpeaker(talkId, speaker, saved) {
	const dialog = openSheet(
		`「${speaker.displayName}」の名前`,
		{},
		actionForm(
			async ({ name }) => {
				await api.renameSpeaker(talkId, speaker.number, name);
				dialog.close();
				await saved();
			},
			textField('話者の名前', 'name', speaker.name),
			element(
				'p',
				{},
				`この講演の、同じ話者の文すべてに付きます。空にすると「話者${speaker.number}」に戻ります。できているノートは作り直しません。`,
			),
			sheetActions(submitButton('保存する', 'main'), closeButton('戻る')),
		),
	);
}
