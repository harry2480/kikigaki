import { api } from '../api.js';
import {
	actionForm,
	closeButton,
	element,
	openSheet,
	selectField,
	sheetActions,
	submitButton,
	textField,
} from '../dom.js';
import { host } from '../lib/host.js';

/** YouTubeのURLから、動画を取り込むか、配信を録音する。 @param {import("../api.js").State} state */
export function openVideo(state) {
	const url = element('input', {
		name: 'url',
		type: 'url',
		required: true,
		maxLength: 2000,
		autocomplete: 'off',
		placeholder: 'https://www.youtube.com/watch?v=…',
	});
	const dialog = openSheet(
		'YouTubeから文字起こしする',
		{ isKept: () => url.value !== '' },
		element(
			'p',
			{},
			`動画と終わった配信は、音だけを${host.name}に取り込みます。配信中なら、今からの音を録音します。`,
		),
		actionForm(
			async ({ url, name, language }) => {
				const { started } = await api.openVideo({ url, name, language });
				dialog.close();
				// 取り込みの進み具合は一覧に、録音は録音の画面に出る
				location.hash = started === 'recording' ? '#/' : '#/talks';
			},
			element('label', {}, 'YouTubeのURL', url),
			textField('講演名（空欄なら動画の題名）', 'name'),
			selectField('言語', 'language', state.languages, 'auto'),
			sheetActions(submitButton('始める', 'main'), closeButton('戻る')),
		),
		element(
			'p',
			{ className: 'hint' },
			'自分が使ってよい動画か、YouTubeの利用規約と、動画の権利を持つ人の決まりを確かめてください。',
		),
	);
	url.focus();
}
