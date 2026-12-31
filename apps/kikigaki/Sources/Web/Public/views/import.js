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
 * ほかの機器で録った音声の取り込み。
 * @param {import("../api.js").State} state @param {() => Promise<void>} saved
 */
export function openImport(state, saved) {
	const file = element('input', { type: 'file', accept: 'audio/*', required: true });
	const submit = submitButton('取り込む', 'main');
	const dialog = openSheet(
		'音声ファイルを取り込む',
		{ className: 'compact' },
		element(
			'p',
			{},
			'録音した講演と同じように、文字起こし、翻訳、ノート作成をします。開始時刻は、ファイルの更新日時から求めます。',
		),
		actionForm(
			async ({ name, language }) => {
				const chosen = file.files?.[0];
				if (!chosen) throw new Error('音声ファイルを選んでください');
				submit.textContent = '取り込んでいます。この画面を開いたままにしてください';
				try {
					await api.importAudio(chosen, { name, language });
				} finally {
					submit.textContent = '取り込む';
				}
				dialog.close();
				await saved();
			},
			element('label', {}, '音声ファイル', file),
			textField('講演名（空欄でもよい）', 'name'),
			selectField('言語', 'language', state.languages, 'auto'),
			submit,
			closeButton('戻る'),
		),
	);
}

/**
 * 終わった講演を、音声から文字起こしし直す。
 * @param {import("../api.js").Talk} talk @param {import("../api.js").State} state
 */
export function openReprocess(talk, state) {
	const dialog = openSheet(
		'文字起こしし直す',
		{ className: 'compact' },
		element(
			'p',
			{},
			'同じ音声から、新しい講演を作ります。この講演の原文、直した文、訳、ノートはそのまま残ります。直した文は、新しい講演には入りません。',
		),
		actionForm(
			async ({ language }) => {
				const created = await api.reprocess(talk.id, language);
				dialog.close();
				location.hash = `#/talks/${created.id}`;
			},
			selectField('言語', 'language', state.languages, talk.language),
			submitButton('文字起こしし直す', 'main'),
			closeButton('戻る'),
		),
	);
}
